// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CryptoKit
import CloudKit
import os

//  SwapStore.swift
//  Seal
//
//  Every swap this phone is part of. Local state is keychain JSON per
//  identity like every other store, wiped by ContentView.wipeLocalAndEngines.

/// One question, two sealed answers, one reveal.
struct SwapRound: Codable, Hashable, Identifiable {
    let number: Int
    var question: String
    var mineSealed = false
    var theirsSealed = false
    var mine: String?
    var theirs: String?
    /// The wax has cracked on this phone.
    var seen = false
    /// Copied into an envelope with "Keep this one".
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

    var id: String { secret.base64EncodedString() }
    var status: Status {
        guard let last = rounds.last else { return .waiting }
        if last.mine != nil, last.theirs != nil { return last.seen ? .open : .ready }
        return last.mineSealed ? .waiting : .answer
    }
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
    /// A swap link was opened. EstateHomeView listens.
    static let linkArrived = Notification.Name("seal.swapLinkArrived")

    private(set) var pairs: [SwapPair] = []
    /// Swaps ended on this phone, so an old invite does not bring one back.
    private var ended: Set<String> = []
    private(set) var ownerHash: String?
    @ObservationIgnored private var relay: SwapRelay
    /// The last answer sent, kept so a retry after a lost reply sends the
    /// same bytes, which the relay takes as the same answer.
    @ObservationIgnored private var lastTry: (key: String, request: SwapSealRequest)?
    @ObservationIgnored private var subscribed: Set<String> = []
    private static let log = Logger(subsystem: "io.github.jasonepage.Seal", category: "swap")

    init(relay: SwapRelay = .live) { self.relay = relay }

    // MARK: - On this phone

    private struct Saved: Codable { var pairs: [SwapPair]; var ended: Set<String> }
    private static func key(_ hash: String) -> String { "seal.swaps.\(hash)" }

    func load(ownerHash hash: String) {
        guard ownerHash != hash else { return }
        ownerHash = hash
        let saved = KeychainStore.load(Self.key(hash)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        pairs = saved?.pairs ?? []
        ended = saved?.ended ?? []
        relay = DemoFixtures.isActive && SwapRelay.devSite == nil ? .memory() : .live
        if DemoFixtures.isActive, SwapRelay.devSite == nil { Task { await seedDemo() } }
    }

    static func wipe(ownerHash hash: String) {
        KeychainStore.delete(key(hash))
        KeychainStore.delete(pendingKey)
        guard shared.ownerHash == hash else { return }
        shared.ownerHash = nil
        shared.pairs = []
        shared.ended = []
    }

    private func save() {
        guard let ownerHash, let data = try? JSONEncoder().encode(Saved(pairs: pairs, ended: ended)) else { return }
        KeychainStore.save(data, for: Self.key(ownerHash))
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

    func markSeen(_ id: String) { editLast(id) { $0.seen = true } }
    func markKept(_ id: String) { editLast(id) { $0.kept = true } }
    private func editLast(_ id: String, _ change: (inout SwapRound) -> Void) {
        guard var p = pair(id), !p.rounds.isEmpty else { return }
        change(&p.rounds[p.rounds.count - 1])
        put(p)
    }

    /// Ends it on this phone only. What the other person holds is theirs.
    func end(_ id: String, sync: SyncEngine) {
        guard let p = pair(id) else { return }
        pairs.removeAll { $0.id == id }
        ended.insert(id)
        save()
        if !DemoFixtures.isActive { Task { await sync.removeSwapSubscription(inbox: SwapCrypto.inbox(p.secret, role: p.role)) } }
    }

    // MARK: - Sealing and opening

    static func trimmed(_ s: String, _ limit: Int) -> String {
        String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    /// Seal my answer. `question` starts the next round; nil answers the open one.
    func seal(_ pair: SwapPair, question: String?, answer: String, myName: String) async throws {
        var pair = pair
        let number = question == nil ? (pair.rounds.last?.number ?? 1) : (pair.rounds.last?.number ?? 0) + 1
        let slot: SwapCrypto.Slot = question == nil ? .second : .first
        let text = Self.trimmed(answer, SwapCrypto.answerLimit)
        let asked = question.map { Self.trimmed($0, SwapCrypto.questionLimit) }
        let note = SwapNote(from: Self.trimmed(myName, SwapCrypto.nameLimit), to: pair.name, role: pair.role, question: asked)
        let key = "\(pair.id)|\(number)|\(slot.rawValue)|\(asked ?? "")|\(text)"
        let request: SwapSealRequest
        if let lastTry, lastTry.key == key { request = lastTry.request }
        else { request = try SwapCrypto.seal(pair.secret, round: number, slot: slot, note: note, answer: text) }
        lastTry = (key, request)
        do {
            try await relay.seal(request)
        } catch SwapRelay.Failure.taken {
            // They asked first, or this answer was already sealed elsewhere.
            // Show what is really there.
            if self.pair(pair.id) != nil { try? await refresh(pair.id) }
            throw question == nil
                ? SwapRelay.Failure.refused("Somebody already answered this with your link.")
                : SwapRelay.Failure.refused("\(pair.name) asked you something first. Answer theirs, then ask yours.")
        }
        lastTry = nil
        if let asked { pair.rounds.append(SwapRound(number: number, question: asked)) }
        pair.rounds[pair.rounds.count - 1].mineSealed = true
        pair.rounds[pair.rounds.count - 1].mine = text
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
            for (number, answer) in zip(numbers, answers) { Self.apply(answer, number: number, to: &pair) }
            guard answers.last?.first != nil else { return pair }
            from += 8
        }
    }

    static func apply(_ answer: SwapRelay.Round, number: Int, to pair: inout SwapPair) {
        guard let firstSide = answer.first,
              let first = try? SwapCrypto.open(firstSide, pair.secret, round: number, slot: .first) else { return }
        let second = answer.second.flatMap { try? SwapCrypto.open($0, pair.secret, round: number, slot: .second) }
        var round = pair.rounds.first { $0.number == number }
            ?? SwapRound(number: number, question: trimmed(first.note.question ?? "", SwapCrypto.questionLimit))
        for side in [first, second].compactMap({ $0 }) {
            if side.note.role == pair.role {
                round.mineSealed = true
                round.mine = side.answer ?? round.mine
            } else {
                round.theirsSealed = true
                round.theirs = side.answer
                if pair.name.isEmpty { pair.name = trimmed(side.note.from, SwapCrypto.nameLimit) }
            }
        }
        if let i = pair.rounds.firstIndex(where: { $0.number == number }) { pair.rounds[i] = round }
        else { pair.rounds.append(round) }
    }

    // MARK: - A link somebody sent

    private static let pendingKey = "seal.swap.pending"

    /// Kept until there is an identity to open it with, so a link opened
    /// before signing in is not lost.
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

    func ensureSubscriptions(sync: SyncEngine) async {
        guard !DemoFixtures.isActive else { return }
        for p in pairs {
            let inbox = SwapCrypto.inbox(p.secret, role: p.role)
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
        guard let request = try? SwapCrypto.seal(secret, round: 1, slot: .first, note: note,
                                                 answer: "That you talked too much. Then I noticed you were the only one asking me questions.") else { return }
        try? await relay.seal(request)
        _ = try? await join(secret, friendHash: DemoFixtures.friendIdentity("Emma").credentialIDHash)
    }
}

extension SyncEngine {
    /// An alert, not a silent wake: the envelope is the news. It names
    /// nobody, like every Seal notification, and fires only for the other
    /// side's answers because each side has its own inbox.
    func ensureSwapSubscription(inbox: String) async -> Bool {
        let subID = "seal.swapsub.v1.\(inbox)"
        if (try? await publicDB.subscription(for: subID)) != nil { return true }
        let subscription = CKQuerySubscription(recordType: "GroupInvite",
                                               predicate: NSPredicate(format: "recipient == %@", "swap.\(inbox)"),
                                               subscriptionID: subID, options: .firesOnRecordCreation)
        let info = CKSubscription.NotificationInfo()
        info.title = "Seal"
        info.alertBody = "Somebody sealed an answer for you. Come and open it."
        info.soundName = "default"
        info.shouldBadge = true
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        return (try? await publicDB.save(subscription)) != nil
    }

    func removeSwapSubscription(inbox: String) async {
        _ = try? await publicDB.deleteSubscription(withID: "seal.swapsub.v1.\(inbox)")
    }
}
