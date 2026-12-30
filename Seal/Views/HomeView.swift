// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UserNotifications

/// The shell. One screen: your envelopes, the people who hold your keys,
/// and anything you guard for somebody else. Profile is one tap off the
/// toolbar, as before.
///
/// This is also where the owner's HEARTBEAT happens. Every launch and every
/// return to the foreground writes one signed line to the estate log saying
/// "I am here." It needs the phone and, if the app lock is on, Face ID. It
/// never needs the hardware key: a living person who lost their key must not
/// be declared dead by their own product.
struct HomeView: View {
    let myRoot: RootIdentity
    @Bindable var identity: IdentityManager
    @Bindable var ceremony: CeremonyManager
    let sync: SyncEngine
    @Bindable var friendStore: FriendStore
    /// One engine per rule (RuleBook.swift). Every rule's heartbeat is
    /// written on every open; the guarded estates (what this phone holds
    /// for others) live on the default rule's engine only, so they are not
    /// fetched once per rule.
    @Bindable var engines: EstateEngines
    private var estateEngine: EstateEngine { engines.main }
    @Bindable var appLock: AppLock
    @Binding var area: AppArea
    let onSignOut: () -> Void
    let onDelete: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    /// Parent Mode lives here rather than in ContentView because it is
    /// presentation state, not an engine (Theme/ParentMode.swift). It is per
    /// identity, so it is rebuilt whenever the signed-in identity changes.
    @State private var parentMode: ParentMode?
    @State private var showProfile = false
    /// Set after a heartbeat that the person asked for by name (Siri, the
    /// Action button, a Shortcut: CheckInIntent). One plain line, then gone.
    @State private var checkInLine: String?
    @State private var lockProblem: String?

    var body: some View {
        shell
        .tint(SealTheme.brass)
        .preferredColorScheme(.dark)
        .environment(\.parentMode, parentMode?.isOn == true)
        .onAppear { ensureParentMode() }
        .onChange(of: myRoot.credentialIDHash) { _, _ in ensureParentMode() }
        .task(id: myRoot.credentialIDHash) {
            guard !DemoFixtures.isActive else { return }
            // Publish unconditionally (see the history of this line in git:
            // a publish gated on prior status once left the one device that
            // most needed to republish as the only one that never did).
            if let endorsement = identity.deviceEndorsement {
                await sync.publishIdentity(myRoot, endorsement: endorsement)
            }
            _ = try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            await MainActor.run { UIApplication.shared.registerForRemoteNotifications() }
            await sync.ensureInviteSubscription(for: myRoot.credentialIDHash)
            // Take the retired messenger's push off this phone. It lives on
            // the server, so an old build's "New sealed message" alert stays
            // registered until something deletes it.
            await sync.retireMessengerSubscriptions(for: myRoot.credentialIDHash)
            await checkInbound()
            await refreshEverything()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.messageArrived)) { _ in
            guard !DemoFixtures.isActive else { return }
            Task {
                await checkInbound()
                await refreshEverything()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !DemoFixtures.isActive {
                Task {
                    try? await UNUserNotificationCenter.current().setBadgeCount(0)
                    await checkInbound()
                    await refreshEverything()
                }
            }
        }
        .alert("Seal", isPresented: Binding(get: { checkInLine != nil }, set: { if !$0 { checkInLine = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(checkInLine ?? "") }
        .alert("Not everything fit", isPresented: Binding(get: { lockProblem != nil }, set: { if !$0 { lockProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(lockProblem ?? "") }
    }

    /// What to say after a check-in the person asked for. Only the true
    /// thing: a phone with nothing sealed has nothing to check in to.
    private func answerCheckInRequest() {
        guard CheckInRequest.consume() else { return }
        if let estate = estateEngine.estate, estate.epochPublished {
            checkInLine = estateEngine.lastError == nil
                ? "You are checked in. The people holding your keys can see you are still here."
                : "Seal could not get online just now. Open the app again when you have a signal, and it will check you in."
        } else {
            checkInLine = "Nothing to check in to yet. Seal your envelopes first, and then a check-in means something."
        }
    }

    /// Anything addressed to this phone that arrives through the directory
    /// rather than through a tap: the other half of a forge handshake, and a
    /// handover receipt somebody issued to us.
    ///
    /// The receipt pull used to live in the Handovers screen, which meant a
    /// custodian only learned they had been handed a key if they went looking
    /// for a page most of them would never open. That screen is gone and this
    /// runs on every launch, every foreground and every push instead, which
    /// is where it should have been.
    private func checkInbound() async {
        await ForgeHandshakeService.check(myRoot: myRoot, identity: identity,
                                          friendStore: friendStore, sync: sync)
        let receipts = ReceiptStore(ownerHash: myRoot.credentialIDHash)
        receipts.loadIfNeeded()
        await ReceiptService.check(myRoot: myRoot, identity: identity,
                                   store: receipts, sync: sync)
        // Swaps: invites from people met, then anything newly sealed.
        await SwapStore.shared.checkInvites(me: myRoot, identity: identity,
                                            friends: friendStore.friends.map(\.identity), sync: sync)
        await SwapStore.shared.refreshAll()
        await SwapStore.shared.ensureSubscriptions(sync: sync)
    }

    /// The heartbeat first, because it is the line that matters most, then
    /// the estates this phone guards.
    private func refreshEverything() async {
        // Only a person opening the app checks in (1.3). A silent push wakes
        // the app in the background, and before 1.3 that wake signed a
        // heartbeat too, which cancels a claim. The signing key works on any
        // unlocked phone, and on a phone with no passcode it always works,
        // so a phone left on a charger could stop every claim forever, with
        // nobody looking at it and around the app lock. CheckInIntent.swift
        // gives the same reasons for never checking in from the background.
        // In the background the owner's record is still read, so the claim
        // warnings below can speak.
        if UIApplication.shared.applicationState == .background {
            for engine in engines.all { await engine.refreshOwner() }
        } else {
            for engine in engines.all { await engine.heartbeat() }
            // 1.3: sets sealed on another phone or before a sign-out keep
            // getting check-ins (OwnedSets.swift). After the main heartbeat.
            let held = engines.all.compactMap(\.estate)
            await OwnedSets.remember(held.filter(\.epochPublished).map(\.id), ownerHash: myRoot.credentialIDHash)
            await OwnedSets.checkIn(identity: identity, ownerHash: myRoot.credentialIDHash,
                                    held: Set(held.map(\.id)),
                                    people: friendStore.friends.map(\.identity.credentialIDHash),
                                    sync: sync)
        }
        // The backup keys the directory lists, so "Protect your account" and
        // Harbor's backup step go away once there is one (1.3). Read only.
        if !DemoFixtures.isActive,
           let backups = try? await sync.fetchBackupCredentials(credentialIDHash: myRoot.credentialIDHash) {
            identity.adoptBackups(backups)
        }
        answerCheckInRequest()
        // The heartbeat just moved, so the owner's own reminders are measured
        // again from now (OwnerNotices). Nothing is posted here; three
        // reminders are scheduled for later and replaced on the next open.
        // One set per rule, filed under that rule's store key.
        for engine in engines.all {
            await OwnerNotices.schedule(engine: engine, ownerHash: engine.storeHash)
            // A key holder with a new device needs a seal, which waits for
            // the owner's tap; this is the line that asks for it. A
            // recipient's new device was already handled by the heartbeat.
            await OwnerNotices.postNewKeyHolderDevices(engine: engine, ownerHash: engine.storeHash)
            // A claim on the owner's own envelopes: said now and once a day
            // (1.3). After a heartbeat there is none, and this clears them.
            await OwnerNotices.postClaimWarnings(engine: engine, ownerHash: engine.storeHash)
        }
        // The "still right?" reminder, at the next due date (SecretReview).
        await SecretReview.schedule(ownerHash: myRoot.credentialIDHash,
                                    hasSecrets: engines.all.contains { !$0.allSecrets.isEmpty },
                                    estateCreatedAt: estateEngine.estate?.createdAt ?? estateEngine.now,
                                    now: estateEngine.now)
        // One question a week, at the next slot (WeeklyQuestion). Decides
        // the pick now so the notification and the screen agree.
        await WeeklyQuestion.schedule(engine: estateEngine, ownerHash: myRoot.credentialIDHash, now: estateEngine.now)
        await estateEngine.refreshGuarded()
        // "Do you still have your key?" at each estate's due date
        // (CustodyReminders). A receipt, never a vote.
        await CustodyReminders.schedule(engine: estateEngine, ownerHash: myRoot.credentialIDHash)
        // The CloudKit push for a guarded estate is silent now, because it
        // fires on the owner's heartbeat too. This is what the person
        // actually sees, and only when the state moved (CustodianNotices).
        await CustodianNotices.post(
            estateEngine.guarded.map { (guarded: $0, state: estateEngine.state(of: $0.estateID)) },
            ownerHash: myRoot.credentialIDHash)
    }

    // MARK: - Shell

    /// Both areas live under this view so that opening the app, on either
    /// one, is still the check-in.
    private var shell: some View {
        AreaTabs(area: $area) {
            SwapHomeView(sync: sync, friends: friendStore.friends.map(\.identity),
                         deliver: { pair, friend in
                             _ = await SwapStore.shared.deliver(pair, to: friend, from: myRoot, identity: identity, sync: sync)
                         },
                         vaultLine: vaultLine, onVault: { area = .vault }, onLock: lockSwap, onDemo: {})
        } vault: { vault }
    }

    /// Swaps are the front of the app now, so what the vault needs is said there too.
    private var vaultLine: String? {
        if engines.all.contains(where: { EstateHomeView.isLoud($0.ownerState) }) { return "Your vault needs you. Tap to look." }
        if let g = estateEngine.guarded.first(where: {
            EstateHomeView.needsYou($0, state: estateEngine.state(of: $0.estateID), departure: estateEngine.departure(of: $0.estateID))
        }) { return "\(g.ownerName.isEmpty ? "Somebody" : g.ownerName)'s envelopes need you. Tap to look." }
        let weekly = WeeklyQuestion.load(ownerHash: myRoot.credentialIDHash)
        if weekly.pending != nil, WeeklyQuestion.isDue(weekly, now: estateEngine.now) { return "Your question of the week is in your vault." }
        return nil
    }

    /// "Lock it in your vault": the kept swap becomes a letter to that
    /// person, and from there it is an ordinary envelope.
    private func lockSwap(_ swap: KeptSwap) {
        let round = swap.round
        var envelope: Envelope
        if let friend = friendStore.friends.first(where: { $0.id == swap.friendHash })?.identity {
            estateEngine.addRecipient(friend)
            envelope = estateEngine.newEnvelope(for: friend.credentialIDHash, title: round.question)
        } else {
            envelope = estateEngine.newEnvelope(forName: swap.name)
            envelope.title = round.question
        }
        func words(_ text: String?, _ kind: SwapAnswer.Kind?) -> String {
            [text ?? "", kind == .photo ? "(A photo, in this envelope.)" : kind == .voice ? "(A voice note, in this envelope.)" : ""]
                .filter { !$0.isEmpty }.joined(separator: "\n")
        }
        envelope.letter = "\(round.question)\n\n\(swap.name):\n\(words(round.theirs, round.theirsKind))\n\n\(myRoot.displayName):\n\(words(round.mine, round.mineKind))"
        estateEngine.updateEnvelope(envelope)
        // An envelope has one voice note, so a second one goes in as a file.
        var voices = 0
        for (kind, mine) in [(round.theirsKind, false), (round.mineKind, true)] {
            guard let kind, let data = SwapMedia.load(swap.secret, round: round.number, mine: mine) else { continue }
            if kind == .voice { voices += 1 }
            do {
                _ = try estateEngine.attachMedia(data, kind: kind == .photo ? .photo : voices == 1 ? .voice : .file, to: envelope.id,
                                                 fileName: "\(mine ? myRoot.displayName : swap.name).\(data.starts(with: Data("RIFF".utf8)) ? "wav" : "m4a")")
            } catch {
                lockProblem = "The words are in your vault, but the \(kind == .photo ? "photo" : "voice note") did not fit. It is still in your kept swaps."
            }
        }
        SwapStore.shared.markLocked(swap.id)
        area = .vault
    }

    private var vault: some View {
        EstateHomeView(myRoot: myRoot, identity: identity, ceremony: ceremony, sync: sync,
                       friendStore: friendStore, engines: engines,
                       appLock: appLock, showing: area == .vault,
                       onOpenProfile: { showProfile = true })
            .sheet(isPresented: $showProfile) {
                ProfileView(myRoot: myRoot, identity: identity, sync: sync,
                            ceremony: ceremony, appLock: appLock,
                            friendStore: friendStore,
                            estateEngine: estateEngine,
                            allEngines: engines.all,
                            parentMode: parentMode,
                            onSignOut: onSignOut, onDelete: onDelete,
                            onClose: { showProfile = false })
                    // A sheet is a separate branch of the tree, so the flag and
                    // the type bump are applied again here.
                    .environment(\.parentMode, parentMode?.isOn == true)
                    .parentTypeScale()
            }
    }

    private func ensureParentMode() {
        if parentMode?.ownerHash != myRoot.credentialIDHash {
            parentMode = ParentMode(ownerHash: myRoot.credentialIDHash)
        }
    }
}
