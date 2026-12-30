// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CryptoKit
import CloudKit
import UIKit
import UserNotifications
import os

//  SwapStore.swift
//  Seal
//
//  Every swap this phone is part of. Swaps belong to the phone, not to an
//  account: a name is all it takes. Local state is keychain JSON, with
//  photos and voice notes in files beside it (SwapMedia).

/// One question, two sealed answers, one reveal.
struct SwapRound: Codable, Hashable, Identifiable {
    let number: Int
    var question: String
    var mineSealed = false
    var theirsSealed = false
    var mine: String?
    var theirs: String?
    /// A photo or voice note came with the words (SwapMedia has the file).
    var mineKind: SwapAnswer.Kind?
    var theirsKind: SwapAnswer.Kind?
    /// The wax has cracked on this phone.
    var seen = false
    /// In the kept swaps.
    var kept = false
    var id: Int { number }
}

struct SwapPair: Codable, Hashable, Identifiable {
    enum Status { case answer, waiting, ready, open }

    let secret: Data
    /// "a" started it, "b" was invited.
    let role: String
    var name: String
    var friendHash: String?
    var rounds: [SwapRound] = []
    /// The name on the envelope a new person opened, so they need not type it.
    var calledMe: String?
    /// How many times the link or a nudge was shared from here.
    var nudges: Int?

    /// What the widget and a notification call it. Not the secret.
    var tag: String { SwapCrypto.inbox(secret, role: role) }
    var id: String { secret.base64EncodedString() }
    /// The round to show: one that is ready and not yet looked at comes
    /// before anything asked since, so no reveal is ever skipped.
    var current: SwapRound? { rounds.first { $0.mine != nil && $0.theirs != nil && !$0.seen } ?? rounds.last }
    var status: Status {
        guard let last = current else { return .waiting }
        if last.mine != nil, last.theirs != nil { return last.seen ? .open : .ready }
        return last.mineSealed ? .waiting : .answer
    }
}

/// A swap worth saving. It outlives the person's place in the list.
struct KeptSwap: Codable, Hashable, Identifiable {
    let secret: Data
    let name: String
    var friendHash: String?
    let round: SwapRound
    let date: Date
    /// Also a letter in the vault.
    var locked = false
    var id: String { "\(secret.base64EncodedString())|\(round.number)" }
}

/// "Swap with me", for somebody who already has Seal: the secret, signed by
/// the sender's phone and encrypted to the reader's.
struct SwapInvite: Codable {
    let secret: Data
    let senderHash: String
    let devicePublicKey: Data
    let signature: Data

    static func aad(_ recipientHash: String) -> Data { Data("seal.swap.invite.v1|\(recipientHash)".utf8) }
    static func signed(_ secret: Data, from sender: String, to recipient: String) -> Data {
        Data("seal.swap.invite.v1|\(sender)|\(recipient)|".utf8) + secret
    }
}
struct SwapInviteEnvelope: Codable { let swapInvite: [HybridWrap.Envelope] }

@Observable
final class SwapStore {
    static let shared = SwapStore()
    /// A swap link was opened. SwapHomeView listens.
    static let linkArrived = Notification.Name("seal.swapLinkArrived")

    private(set) var pairs: [SwapPair] = []
    /// What people see on this person's envelopes.
    private(set) var name = ""
    /// Swaps opened, ever. It only goes up.
    private(set) var opened = 0
    private(set) var kept: [KeptSwap] = []
    /// The envelope a widget or a notification asked for, by tag.
    var wanted: String?
    /// Swaps ended on this phone, so an old invite does not bring one back.
    private var ended: Set<String> = []
    private(set) var ownerHash: String?
    @ObservationIgnored private var relay: SwapRelay
    /// The last answer sent, kept so a retry after a lost reply sends the
    /// same bytes, which the relay takes as the same answer.
    @ObservationIgnored private var lastTry: (key: String, answer: SwapAnswer, request: SwapSealRequest)?
    @ObservationIgnored private var subscribed: Set<String> = []
    private static let log = Logger(subsystem: "io.github.jasonepage.Seal", category: "swap")

    init(relay: SwapRelay = .live) { self.relay = relay }

    // MARK: - On this phone

    private struct Saved: Codable {
        var pairs: [SwapPair] = []
        var ended: Set<String> = []
        var name: String?
        var opened: Int?
        var kept: [KeptSwap]?
    }
    private static let phone = "phone"
    private static func key(_ owner: String) -> String { "seal.swaps.\(owner)" }
    private static func saved(_ owner: String) -> Saved? {
        KeychainStore.load(key(owner)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    /// At launch, and again when somebody signs in to the vault.
    func load(identity: RootIdentity?) {
        let owner = DemoFixtures.isActive ? DemoFixtures.me.credentialIDHash : Self.phone
        if ownerHash != owner {
            ownerHash = owner
            let saved = Self.saved(owner) ?? Saved()
            (pairs, ended, name) = (saved.pairs, saved.ended, saved.name ?? "")
            (opened, kept) = (saved.opened ?? 0, saved.kept ?? [])
            relay = DemoFixtures.isActive && SwapRelay.devSite == nil ? .memory() : .live
            if DemoFixtures.isActive, SwapRelay.devSite == nil { Task { await seedDemo() } }
        }
        if let identity, name.isEmpty { rename(identity.displayName) }
        // Swaps used to be filed under the account. Bring them over once.
        if owner == Self.phone, let hash = identity?.credentialIDHash, let old = Self.saved(hash) {
            pairs += old.pairs.filter { pair($0.id) == nil }
            ended.formUnion(old.ended)
            if save() { KeychainStore.delete(Self.key(hash)) }
        }
        publish()
    }

    func rename(_ new: String) {
        name = Self.trimmed(new, SwapCrypto.nameLimit)
        save()
    }

    static func wipe(ownerHash hash: String) {
        for pair in saved(hash)?.pairs ?? [] { for r in pair.rounds { SwapMedia.delete(pair.secret, round: r.number) } }
        for k in saved(hash)?.kept ?? [] { SwapMedia.delete(k.secret, round: k.round.number) }
        KeychainStore.delete(key(hash))
        KeychainStore.delete(pendingKey)
        guard shared.ownerHash == hash else { return }
        shared.ownerHash = nil
        (shared.pairs, shared.ended, shared.name, shared.opened, shared.kept) = ([], [], "", 0, [])
        shared.publish()
    }

    /// Everything about swaps, off this phone.
    func erase(sync: SyncEngine) {
        guard let ownerHash else { return }
        for p in pairs { stopListening(p, sync) }
        Self.wipe(ownerHash: ownerHash)
        load(identity: nil)
    }

    @discardableResult
    private func save() -> Bool {
        publish()
        guard let ownerHash,
              let data = try? JSONEncoder().encode(Saved(pairs: pairs, ended: ended, name: name, opened: opened, kept: kept)) else { return false }
        return KeychainStore.save(data, for: Self.key(ownerHash))
    }

    /// The widget's list: only what is waiting on this person.
    private func publish() {
        SwapShared.record(sorted.filter { $0.status == .answer || $0.status == .ready }
            .map { SwapWaiting(name: $0.name, answer: $0.status == .answer, tag: $0.tag) })
    }

    private func put(_ pair: SwapPair) {
        if let i = pairs.firstIndex(where: { $0.id == pair.id }) {
            guard pairs[i] != pair else { return }
            pairs[i] = pair
        } else {
            pairs.insert(pair, at: 0)
        }
        save()
    }

    func pair(_ id: String) -> SwapPair? { pairs.first { $0.id == id } }

    /// Waiting on me first: that envelope is the reason to open Seal.
    var sorted: [SwapPair] {
        let order: [SwapPair.Status: Int] = [.ready: 0, .answer: 1, .open: 2, .waiting: 3]
        return pairs.enumerated().sorted {
            (order[$0.element.status]!, $0.offset) < (order[$1.element.status]!, $1.offset)
        }.map(\.element)
    }

    func markSeen(_ id: String, _ number: Int) {
        guard pair(id)?.rounds.first(where: { $0.number == number })?.seen == false else { return }
        opened += 1
        edit(id, number) { $0.seen = true }
    }
    func markNudged(_ id: String) {
        guard var p = pair(id) else { return }
        p.nudges = (p.nudges ?? 0) + 1
        put(p)
    }
    private func edit(_ id: String, _ number: Int, _ change: (inout SwapRound) -> Void) {
        guard var p = pair(id), let i = p.rounds.firstIndex(where: { $0.number == number }) else { return }
        change(&p.rounds[i])
        put(p)
    }

    func keep(_ id: String, _ number: Int) {
        guard let p = pair(id), let round = p.rounds.first(where: { $0.number == number }), !round.kept else { return }
        kept.insert(KeptSwap(secret: p.secret, name: p.name, friendHash: p.friendHash, round: round, date: .now), at: 0)
        edit(id, number) { $0.kept = true }
    }
    func markLocked(_ id: String) {
        guard let i = kept.firstIndex(where: { $0.id == id }) else { return }
        kept[i].locked = true
        save()
    }
    func unkeep(_ id: String) {
        guard let k = kept.first(where: { $0.id == id }) else { return }
        kept.removeAll { $0.id == id }
        if let i = pairs.firstIndex(where: { $0.secret == k.secret }),
           let j = pairs[i].rounds.firstIndex(where: { $0.number == k.round.number }) { pairs[i].rounds[j].kept = false }
        else { SwapMedia.delete(k.secret, round: k.round.number) }
        save()
    }

    /// Ends it on this phone only. What the other person holds is theirs.
    func end(_ id: String, sync: SyncEngine) {
        guard let p = pair(id) else { return }
        pairs.removeAll { $0.id == id }
        ended.insert(id)
        for r in p.rounds where !kept.contains(where: { $0.secret == p.secret && $0.round.number == r.number }) {
            SwapMedia.delete(p.secret, round: r.number)
        }
        save()
        stopListening(p, sync)
    }
    private func stopListening(_ p: SwapPair, _ sync: SyncEngine) {
        guard !DemoFixtures.isActive else { return }
        subscribed.remove(p.tag)
        Task { await sync.removeSwapSubscription(inbox: p.tag) }
    }

    // MARK: - Sealing and opening

    static func trimmed(_ s: String, _ limit: Int) -> String {
        String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    /// Seal my answer. `question` starts the next round; nil answers the open one.
    func seal(_ pair: SwapPair, question: String?, answer: SwapAnswer) async throws {
        var pair = pair
        let number = question == nil ? (pair.rounds.last?.number ?? 1) : (pair.rounds.last?.number ?? 0) + 1
        let slot: SwapCrypto.Slot = question == nil ? .second : .first
        var answer = answer
        answer.text = Self.trimmed(answer.text, SwapCrypto.answerLimit)
        let asked = question.map { Self.trimmed($0, SwapCrypto.questionLimit) }
        let note = SwapNote(from: name, to: pair.name, role: pair.role, question: asked)
        let key = "\(pair.id)|\(number)|\(slot.rawValue)|\(asked ?? "")"
        let request: SwapSealRequest
        if let lastTry, lastTry.key == key, lastTry.answer == answer { request = lastTry.request }
        else { request = try SwapCrypto.seal(pair.secret, round: number, slot: slot, note: note, answer: answer) }
        lastTry = (key, answer, request)
        do {
            try await relay.seal(request)
        } catch SwapRelay.Failure.taken {
            // They asked first, or this answer was already sealed elsewhere.
            // Show what is really there.
            if self.pair(pair.id) != nil { try? await refresh(pair.id) }
            throw question == nil ? SwapRelay.Failure.linkUsed : .askedFirst(pair.name)
        }
        lastTry = nil
        pair.nudges = 0
        if let asked { pair.rounds.append(SwapRound(number: number, question: asked)) }
        pair.rounds[pair.rounds.count - 1].mineSealed = true
        pair.rounds[pair.rounds.count - 1].mine = answer.text
        pair.rounds[pair.rounds.count - 1].mineKind = answer.kind
        if let data = answer.data { try? SwapMedia.save(data, pair.secret, round: number, mine: true) }
        put(pair)
        try? await refresh(pair.id)
    }

    /// Look at the open round and any after it.
    func refresh(_ id: String) async throws {
        guard let known = pair(id) else { return }
        let fresh = try await read(known)
        // Something may have changed while the relay answered; never undo it.
        guard pair(id) == known else { return }
        put(fresh)
    }

    func refreshAll() async {
        for p in pairs {
            do { try await refresh(p.id) }
            catch { Self.log.error("refresh: \(error.localizedDescription, privacy: .public)") }
        }
    }

    private func read(_ start: SwapPair) async throws -> SwapPair {
        var pair = start
        var from = max(1, pair.rounds.last?.number ?? 1)
        while true {
            let numbers = Array(from..<(from + 8))
            let answers = try await relay.read(numbers.map {
                .init(first: SwapCrypto.name(pair.secret, $0, .first), second: SwapCrypto.name(pair.secret, $0, .second))
            })
            for (number, var answer) in zip(numbers, answers) {
                Self.apply(answer, number: number, to: &pair, files: keepFile)
                // A photo or voice note: both are in, but it only comes by itself.
                let round = pair.rounds.first { $0.number == number }
                if let round, round.mineSealed, round.theirsSealed, round.mine == nil || round.theirs == nil,
                   answer.first?.big == true || answer.second?.big == true {
                    answer = try await relay.read([.init(first: SwapCrypto.name(pair.secret, number, .first), second: SwapCrypto.name(pair.secret, number, .second))])[0]
                    Self.apply(answer, number: number, to: &pair, files: keepFile)
                }
            }
            guard answers.last?.first != nil else { return pair }
            from += 8
        }
    }

    private func keepFile(_ pair: SwapPair, _ round: Int, _ mine: Bool, _ data: Data) {
        try? SwapMedia.save(data, pair.secret, round: round, mine: mine)
    }

    static func apply(_ answer: SwapRelay.Round, number: Int, to pair: inout SwapPair,
                      files: (SwapPair, Int, Bool, Data) -> Void = { _, _, _, _ in }) {
        guard let firstSide = answer.first,
              let first = try? SwapCrypto.open(firstSide, pair.secret, round: number, slot: .first) else { return }
        let second = answer.second.flatMap { try? SwapCrypto.open($0, pair.secret, round: number, slot: .second) }
        var round = pair.rounds.first { $0.number == number }
            ?? SwapRound(number: number, question: trimmed(first.note.question ?? "", SwapCrypto.questionLimit))
        for side in [first, second].compactMap({ $0 }) {
            if side.note.role == pair.role {
                round.mineSealed = true
                if let a = side.answer {
                    (round.mine, round.mineKind) = (a.text, a.kind)
                    if let data = a.data { files(pair, number, true, data) }
                }
            } else {
                round.theirsSealed = true
                if let a = side.answer {
                    (round.theirs, round.theirsKind) = (a.text, a.kind)
                    if let data = a.data { files(pair, number, false, data) }
                }
                if pair.role == "b", pair.calledMe == nil { pair.calledMe = trimmed(side.note.to, SwapCrypto.nameLimit) }
                if pair.name.isEmpty { pair.name = trimmed(side.note.from, SwapCrypto.nameLimit) }
            }
        }
        if let i = pair.rounds.firstIndex(where: { $0.number == number }) { pair.rounds[i] = round }
        else { pair.rounds.append(round) }
    }

    // MARK: - A link somebody sent

    private static let pendingKey = "seal.swap.pending"

    /// Kept until it opens, so a link tapped with no signal is not lost.
    static func receive(_ url: URL) {
        guard let secret = SwapCrypto.secret(from: url) else { return }
        KeychainStore.save(secret, for: pendingKey)
        NotificationCenter.default.post(name: linkArrived, object: nil)
    }

    /// The swap behind a waiting link, or nil when there is no link.
    func joinPending() async throws -> String? {
        guard let secret = KeychainStore.load(Self.pendingKey) else { return nil }
        do {
            let id = try await join(secret, friendHash: nil)
            KeychainStore.delete(Self.pendingKey)
            return id
        } catch SwapRelay.Failure.nothingThere {
            // Any other failure keeps the link, and the next launch tries again.
            KeychainStore.delete(Self.pendingKey)
            throw SwapRelay.Failure.nothingThere
        }
    }

    @discardableResult
    func join(_ secret: Data, friendHash: String?) async throws -> String {
        let new = SwapPair(secret: secret, role: "b", name: "", friendHash: friendHash)
        if pair(new.id) != nil { return new.id }
        let found = try await read(new)
        guard !found.rounds.isEmpty else { throw SwapRelay.Failure.nothingThere }
        ended.remove(new.id)
        if name.isEmpty, let called = found.calledMe { rename(called) }
        put(found)
        return new.id
    }

    // MARK: - People who already have Seal

    /// Put the swap straight into a friend's app. False when they have no
    /// phone to deliver to; the link always works.
    func deliver(_ pair: SwapPair, to friend: RootIdentity, from me: RootIdentity, identity: IdentityManager, sync: SyncEngine) async -> Bool {
        guard !DemoFixtures.isActive, let deviceKey = identity.deviceKey else { return false }
        do {
            guard let (_, endorsements) = try await sync.fetchIdentity(credentialIDHash: friend.credentialIDHash) else { return false }
            let bundles = IdentityManager.verifiedDevices(root: friend, endorsements: endorsements).map(\.kemBundlePublicKeys)
            guard !bundles.isEmpty else { return false }
            let signature = try deviceKey.signature(for: SwapInvite.signed(pair.secret, from: me.credentialIDHash, to: friend.credentialIDHash))
            let invite = SwapInvite(secret: pair.secret, senderHash: me.credentialIDHash,
                                    devicePublicKey: deviceKey.publicKey.x963Representation, signature: signature.derRepresentation)
            let wraps = try HybridWrap.wrapToAll(JSONEncoder().encode(invite), to: bundles, aad: SwapInvite.aad(friend.credentialIDHash))
            try await sync.saveGroupInvite(recipientHash: friend.credentialIDHash, payload: JSONEncoder().encode(SwapInviteEnvelope(swapInvite: wraps)))
            return true
        } catch {
            Self.log.error("deliver: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Invites from people this phone has met. Anybody else needs the link.
    func checkInvites(me: RootIdentity, identity: IdentityManager, friends: [RootIdentity], sync: SyncEngine) async {
        guard !DemoFixtures.isActive,
              let payloads = try? await sync.fetchGroupInvites(recipientHash: me.credentialIDHash) else { return }
        for payload in payloads {
            guard let envelope = try? JSONDecoder().decode(SwapInviteEnvelope.self, from: payload),
                  let plain = identity.kemPrivateBundles.lazy.compactMap({
                      try? HybridWrap.openAny(envelope.swapInvite, with: $0, aad: SwapInvite.aad(me.credentialIDHash))
                  }).first,
                  let invite = try? JSONDecoder().decode(SwapInvite.self, from: plain), invite.secret.count == 32 else { continue }
            let id = invite.secret.base64EncodedString()
            guard pair(id) == nil, !ended.contains(id),
                  let friend = friends.first(where: { $0.credentialIDHash == invite.senderHash }),
                  let (_, endorsements) = try? await sync.fetchIdentity(credentialIDHash: friend.credentialIDHash),
                  identity.verify(signature: invite.signature,
                                  over: SwapInvite.signed(invite.secret, from: invite.senderHash, to: me.credentialIDHash),
                                  deviceKey: invite.devicePublicKey, claimedRoot: friend, endorsements: endorsements) else { continue }
            _ = try? await join(invite.secret, friendHash: friend.credentialIDHash)
        }
    }

    /// After the first envelope: ask to be told, then ask Apple to tell us.
    func listen(_ sync: SyncEngine) async {
        guard !DemoFixtures.isActive else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        UIApplication.shared.registerForRemoteNotifications()
        await ensureSubscriptions(sync: sync)
    }

    func ensureSubscriptions(sync: SyncEngine) async {
        guard !DemoFixtures.isActive else { return }
        for p in pairs {
            let inbox = p.tag
            guard !subscribed.contains(inbox) else { continue }
            if await sync.ensureSwapSubscription(inbox: inbox) { subscribed.insert(inbox) }
        }
    }

    // MARK: - The demo

    /// One envelope waiting, so a reviewer can do a whole swap alone.
    private func seedDemo() async {
        guard pairs.isEmpty else { return }
        let secret = SwapCrypto.newSecret()
        let note = SwapNote(from: "Emma", to: DemoFixtures.me.displayName, role: "a", question: SwapQuestions.all[0])
        rename(DemoFixtures.me.displayName)
        guard let request = try? SwapCrypto.seal(secret, round: 1, slot: .first, note: note,
                                                 answer: .init(text: "That you talked too much. Then I noticed you were the only one asking me questions.")) else { return }
        try? await relay.seal(request)
        _ = try? await join(secret, friendHash: DemoFixtures.friendIdentity("Emma").credentialIDHash)
    }
}

extension SyncEngine {
    static let swapSubscription = "seal.swapsub.v1."

    /// An alert, not a silent wake: the envelope is the news. It names
    /// nobody, like every Seal notification, and fires only for the other
    /// side's answers because each side has its own inbox.
    func ensureSwapSubscription(inbox: String) async -> Bool {
        let subID = Self.swapSubscription + inbox
        if (try? await publicDB.subscription(for: subID)) != nil { return true }
        let subscription = CKQuerySubscription(recordType: "GroupInvite",
                                               predicate: NSPredicate(format: "recipient == %@", "swap.\(inbox)"),
                                               subscriptionID: subID, options: .firesOnRecordCreation)
        let info = CKSubscription.NotificationInfo()
        info.title = "Seal"
        info.alertBody = "An envelope just arrived. Somebody sealed an answer for you."
        info.soundName = "default"
        info.shouldBadge = true
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        return (try? await publicDB.save(subscription)) != nil
    }

    func removeSwapSubscription(inbox: String) async {
        _ = try? await publicDB.deleteSubscription(withID: Self.swapSubscription + inbox)
    }
}
