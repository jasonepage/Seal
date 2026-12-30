// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//
//  ContentView.swift
//  Seal
//

import SwiftUI

struct ContentView: View {
    @State private var identity: IdentityManager
    @State private var ceremony: CeremonyManager?
    @State private var sync = SyncEngine()
    @State private var friendStore: FriendStore?
    /// One engine per rule (RuleBook.swift, RELEASE.md section 13). The
    /// default rule first; "Bills and medical" from an older build shows
    /// up as the second rule; up to three.
    @State private var engines: EstateEngines?
    @State private var appLock: AppLock?
    @State private var showBackupPrompt = false
    @State private var showRecoveryNotice = false
    /// A keychain write failed (KeychainStore.writeFailed). Shown at most
    /// once a minute so a phone that keeps failing is not a wall of alerts.
    @State private var showKeychainFailure = false
    @State private var keychainFailureShownAt: Date?
    @Environment(\.scenePhase) private var scenePhase

    /// Swaps, or the vault. The app opens on Swaps.
    @State private var area: AppArea = .swaps

    /// The ceremony has to exist before the first frame is drawn.
    ///
    /// It used to be built in `.onAppear`. On a phone with no identity yet,
    /// both branches of the Group below were false, so the Group drew
    /// nothing at all, and `.onAppear` does not fire on a view with no
    /// content. Nothing ran, nothing was drawn, and the app came up to a
    /// blank white screen and stayed there. Building the ceremony here means
    /// the registration screen is on screen from the first frame.
    init() {
        let identity = IdentityManager()
        _identity = State(initialValue: identity)
        _ceremony = State(initialValue: CeremonyManager(identity: identity))
    }

    var body: some View {
        Group {
            if let root = identity.rootIdentity, let ceremony, let engines, let friendStore, let appLock {
                HomeView(myRoot: root, identity: identity, ceremony: ceremony,
                         sync: sync, friendStore: friendStore, engines: engines,
                         appLock: appLock, area: $area,
                         onSignOut: performSignOut, onDelete: performDelete)
                    // Blocking, by design (FR-3, UI.md §3.1): this is the one
                    // moment the person is holding their key and thinking
                    // about it, and skipping it is the one choice here that
                    // can't be undone later. A full-screen cover can't be
                    // swiped away, so the only ways out are adding a key or
                    // accepting the risk explicitly.
                    .fullScreenCover(isPresented: $showBackupPrompt) {
                        BackupKeyPrompt(myRoot: root, ceremony: ceremony, sync: sync) {
                            showBackupPrompt = false
                        }
                    }
                    // After a backup-key recovery (FR-3): say plainly that the
                    // main key is gone and what to do about it. Shown once, 
                    // the keys panel keeps a standing notice, so this doesn't
                    // need to nag, only to land.
                    .fullScreenCover(isPresented: $showRecoveryNotice) {
                        RecoveredIdentityNotice(myRoot: root) {
                            RecoveryNotice.acknowledge(ownerHash: root.credentialIDHash)
                            showRecoveryNotice = false
                        }
                    }
            } else if let ceremony {
                // Swaps need a name and nothing else. The account and the key
                // belong to the vault, so they are asked for only there.
                AreaTabs(area: $area) {
                    SwapHomeView(sync: sync, onVault: { area = .vault }, onDemo: { ceremony.activateDemo() })
                } vault: {
                    RegistrationView(ceremony: ceremony, sync: sync)
                }
            } else {
                // Should not happen now that the ceremony is built in init,
                // but a view that draws nothing is also a view that never
                // appears, and that is what a blank white screen is made of.
                SealTheme.ink.ignoresSafeArea()
            }
        }
        .onAppear { setupEngines() }
        .onOpenURL { url in
            area = .swaps
            // The widget: seal://swap/<tag>. Anything else is a swap link.
            if url.scheme == "seal", url.host() == "swap" { SwapStore.shared.wanted = url.lastPathComponent }
            else { SwapStore.receive(url) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.openVault)) { _ in area = .vault }
        .onAppear { if AppDelegate.vaultStop != nil { area = .vault } }
        .onChange(of: SwapStore.shared.wanted) { _, tag in if tag != nil { area = .swaps } }
        #if DEBUG
        // The simulator has no associated domains: SEAL_SWAP_LINK opens one.
        .onAppear { ProcessInfo.processInfo.environment["SEAL_SWAP_LINK"].flatMap(URL.init(string:)).map(SwapStore.receive) }
        #endif
        .onChange(of: identity.rootIdentity?.credentialIDHash) { _, new in
            setupEngines()
            // Fresh ceremony THIS session (not an app relaunch), and this
            // identity has no backup key yet → the FR-3 prompt.
            //
            // "No backup key yet" is read off the identity we just stored,
            // which is what makes this fire in the right places without a
            // second flag: a fresh registration has none, a sign-in carries
            // whatever the directory published. So registering prompts,
            // signing in on a phone whose identity still has no backup key
            // prompts (it should, nothing has changed about the risk), and
            // signing in on an identity that already has one stays quiet.
            let hasBackup = !(identity.rootIdentity?.backupCredentials ?? []).isEmpty
            let recovered = new.map { RecoveryNotice.needsAcknowledgement(ownerHash: $0) } ?? false
            // A phone that just came back from the dead has a more urgent
            // truth to tell than "add a backup key", and telling it to add
            // one would be advice it cannot take, since that needs the root
            // key it no longer has.
            if new != nil, ceremony?.phase == .sealed, !DemoFixtures.isActive, recovered {
                showRecoveryNotice = true
            } else if new != nil, ceremony?.phase == .sealed, !DemoFixtures.isActive, !hasBackup {
                showBackupPrompt = true
            }
        }
        .overlay {
            if let appLock, appLock.isLocked { AppLockScreen(lock: appLock) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { appLock?.lockIfEnabled() }
        }
        .onReceive(NotificationCenter.default.publisher(for: KeychainStore.writeFailed)) { _ in
            if let last = keychainFailureShownAt, Date().timeIntervalSince(last) < 60 { return }
            keychainFailureShownAt = Date()
            showKeychainFailure = true
        }
        .alert("Seal could not save that", isPresented: $showKeychainFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This phone would not store your latest change. Everything saved before it is still here. Try again in a moment. If this keeps happening, restart the phone.")
        }
    }

    /// Stores are namespaced per identity, a new identity sees no data
    /// from previous ones.
    private func setupEngines() {
        if ceremony == nil { ceremony = CeremonyManager(identity: identity) }
        guard let hash = identity.rootIdentity?.credentialIDHash else { return }
        if friendStore?.ownerHash != hash {
            friendStore = FriendStore(ownerHash: hash)
        }
        if engines?.ownerHash != hash {
            engines = EstateEngines(ownerHash: hash, identity: identity, sync: sync)
        }
        if appLock?.ownerHash != hash {
            appLock = AppLock(ownerHash: hash)
        }
        ProfilePhoto.shared.load(ownerHash: hash)
        PersonPhotos.shared.load(ownerHash: hash)
        SwapStore.shared.load(identity: identity.rootIdentity)
    }

    /// Clear all of this identity's local data + engines (shared by sign-out
    /// and delete). Reads the identity hash BEFORE the identity is cleared.
    private func wipeLocalAndEngines() {
        if let hash = identity.rootIdentity?.credentialIDHash {
            FriendStore.wipe(ownerHash: hash)
            EstateEngine.wipe(ownerHash: hash)   // every rule's estate, logs, guarded index and media
            RuleBook.wipe(ownerHash: hash)       // the list of rules itself
            ReceiptStore.wipe(ownerHash: hash)   // receipts are evidence, never leave them behind
            TimestampStore.wipe(ownerHash: hash)
            AppLock.wipe(ownerHash: hash)
            ProfilePhoto.wipe(ownerHash: hash)       // the owner's own picture
            PersonPhotos.wipe(ownerHash: hash)       // the pictures of people met
            CustodianNotices.wipe(ownerHash: hash)   // what this phone has already announced
            OwnerNotices.wipe(ownerHash: hash)       // the owner's own scheduled reminders
            for storeHash in RuleBook.allStoreHashes(ownerHash: hash) where storeHash != hash {
                OwnerNotices.wipe(ownerHash: storeHash)   // and every other rule's
            }
            FirstStepsDone.wipe(ownerHash: hash)     // a recipient's check marks on "what to do first"
            CheckInShared.wipe()                     // the widget's two numbers
            SecretReview.wipe(ownerHash: hash)       // the "still right?" schedule
            WeeklyQuestion.wipe(ownerHash: hash)     // the one question a week
            CustodyReminders.wipe(ownerHash: hash)   // the "still have your key?" schedule
        }
        friendStore = nil
        engines = nil
        appLock = nil
        ceremony?.resetPhase()
        sync.resetStatus()
    }

    /// Sign out: wipe local data but KEEP this device's key, so re-login on
    /// this phone is recognized as the same device.
    /// Swaps stay: they belong to the phone, not to the account.
    private func performSignOut() {
        wipeLocalAndEngines()
        DemoFixtures.deactivate()   // exit demo if a reviewer was in it
        identity.signOut()
        SwapStore.shared.load(identity: nil)
    }

    /// Delete identity: wipe local data AND this device's keys, nothing of
    /// this identity remains on the phone. The directory tombstone (write-once
    /// marker + tier flip) is written by ProfileView.deleteIdentity BEFORE this
    /// local wipe runs, so sign-in is refused and no device can republish it.
    private func performDelete() {
        wipeLocalAndEngines()
        SwapStore.shared.erase(sync: sync)
        DemoFixtures.deactivate()   // exit demo if a reviewer was in it
        identity.reset()
        SwapStore.shared.load(identity: nil)
    }
}

enum AppArea: Hashable { case swaps, vault }

/// The two halves of the app: Swaps, which is every day, and the vault,
/// which is letters, key holders and what opens when.
struct AreaTabs<Swaps: View, Vault: View>: View {
    @Binding var area: AppArea
    @ViewBuilder var swaps: Swaps
    @ViewBuilder var vault: Vault

    var body: some View {
        VStack(spacing: 0) {
            // FR-23: the demo badge has a strip of its own, so it can never
            // sit on a title or a button.
            if DemoFixtures.showWatermark { DemoWatermark().padding(.vertical, 4) }
            TabView(selection: $area) {
                swaps.tabItem { Label("Swaps", systemImage: "arrow.left.arrow.right") }.tag(AppArea.swaps)
                vault.tabItem { Label("Vault", systemImage: "lock.fill") }.tag(AppArea.vault)
            }
            .tint(SealTheme.brass)
            .toolbarBackground(SealTheme.ink, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
        }
        .background(SealTheme.ink.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

#Preview {
    ContentView()
}
