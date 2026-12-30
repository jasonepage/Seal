// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CryptoKit
import os

//  EstateEngine.swift
//  Seal
//
//  THE ORCHESTRATION LAYER. Everything with a side effect lives here:
//  keychain, CloudKit, timestamps, the key ceremony. The pure pieces it
//  drives are EstateKeys, EstateLog, ReleaseFeed and ReleaseMachine, and
//  every decision about state is delegated to them.
//
//  One engine per signed-in identity. The same person can be an OWNER (their
//  own estate), a CUSTODIAN (of other people's estates) and a RECIPIENT, so
//  the engine carries all three sides.
//
//  Clock: injected. Nothing here reads Date().

@Observable
final class EstateEngine {

    let ownerHash: String
    let identity: IdentityManager
    let sync: SyncEngine
    let clock: Clock

    /// My own estate, if I have started one.
    private(set) var estate: Estate?
    /// My own estate's admitted events and derived state.
    private(set) var ownerEvents: [EstateEvent] = []
    private(set) var ownerSnapshot: ReleaseSnapshot?
    /// Estates I guard or receive from.
    private(set) var guarded: [GuardedEstate] = []
    private(set) var guardedEvents: [String: [EstateEvent]] = [:]
    private(set) var guardedSnapshots: [String: ReleaseSnapshot] = [:]
    private(set) var isWorking = false
    private(set) var lastError: String?
    /// Custodians whose endorsed phones no longer match the ones their share
    /// was wrapped to at the last seal. Found by `refreshOwner`, shown on the
    /// home screen, and cleared by the next epoch. Empty for an estate
    /// sealed before `publishedCustodianDevices` existed, because there is
    /// nothing to compare against until it seals once more.
    private(set) var custodiansWithNewPhones: [Custodian] = []

    private var directoryCache: [String: (RootIdentity, [DeviceEndorsement])] = [:]

    /// The background refresh of recipients' release wraps, while one is
    /// running (`coverNewRecipientDevices`). Kept so a second refresh joins
    /// the first instead of racing it, and so `sealAndPublish` can wait for
    /// it before writing tables of its own.
    @ObservationIgnored private var recipientWrapTask: Task<Void, Never>? = nil

    static let log = Logger(subsystem: "io.github.jasonepage.Seal", category: "estate")

    /// Posted after any refresh so screens re-read state.
    static let changed = Notification.Name("seal.estate.changed")

    /// WHICH RULE THIS ENGINE RUNS (RELEASE.md section 13, and section 10
    /// for how it started). One rule is one box of keys: its own key
    /// holders, its own numbers, its own Estate Key, shares and tables.
    /// Nothing in the key hierarchy is shared between two rules, which is
    /// the whole point: a release of one opens nothing in another. Same
    /// engine, same code, different local storage (`storeHash`), and the
    /// key holders see each rule from one person as its own estate.
    /// `RuleSlot` and the list of them live in RuleBook.swift.
    private(set) var slot: RuleSlot
    /// The key every local store of this engine is filed under. The
    /// identity hash for the default rule (unchanged from before rules
    /// existed, so nothing already on a phone moves), a prefixed one for
    /// every other rule. `ownerHash` stays the identity hash everywhere the
    /// record or the directory is concerned.
    let storeHash: String

    /// When this phone first saw each event (FirstSeen.swift, REVIEW.md
    /// finding 1). The feed's time for a claim or a tap is never earlier
    /// than this phone's own first sight of it.
    private var firstSeen = FirstSeen()

    init(ownerHash: String, identity: IdentityManager, sync: SyncEngine, clock: Clock = Clocks.current, slot: RuleSlot = .main) {
        self.ownerHash = ownerHash
        self.identity = identity
        self.sync = sync
        self.clock = clock
        self.slot = slot
        self.storeHash = slot.storeHash(ownerHash: ownerHash)
        estate = EstateStore.load(ownerHash: storeHash)
        guarded = CustodianVault.load(ownerHash: storeHash)
        let logs = EstateLogStore.load(ownerHash: storeHash)
        if let estate { ownerEvents = logs[estate.id] ?? [] }
        for g in guarded { guardedEvents[g.estateID] = logs[g.estateID] ?? [] }
        if let saved = FirstSeenStore.load(ownerHash: storeHash) {
            firstSeen = saved
        } else {
            // First run with the table: everything already here is trusted
            // at its own time, once, so an upgrade does not restart a claim
            // everyone had already been warned about.
            firstSeen.seed(ownerEvents + guardedEvents.values.flatMap { $0 })
            FirstSeenStore.save(firstSeen, ownerHash: storeHash)
        }
        recomputeAll()
    }

    /// Records the moment this phone first held these events, and prunes
    /// ids no log holds any more. Called after every merge.
    private func noteSeen(_ events: [EstateEvent], at seenAt: Date) {
        guard firstSeen.note(events, at: seenAt) else { return }
        let live = Set((ownerEvents + guardedEvents.values.flatMap { $0 }).map(\.id))
        firstSeen.keep(only: live)
        FirstSeenStore.save(firstSeen, ownerHash: storeHash)
    }

    enum EngineError: LocalizedError {
        case noDeviceKey
        case noEstate
        case notReady(String)
        /// who it is about, and why the directory said no.
        case directory(who: String, why: String)
        case notAllowed(String)
        case noShare
        case notReleased

        var errorDescription: String? {
            switch self {
            case .noDeviceKey: "This phone has no device key. Sign in again."
            case .noEstate: "You have not started your envelopes yet."
            case .notReady(let why): why
            // Names the PERSON and the actual reason. It used to print eight
            // hex characters of a hash and then blame the connection, which
            // was the one cause it could not be: a network failure throws out
            // of CloudKit and never reaches here.
            case .directory(let who, let why): "This is about \(who).\n\nSeal stopped because \(why)"
            case .notAllowed(let why): why
            case .noShare: "This phone cannot open your piece of the key. It was made for another phone or key of yours. Use that one, or ask the writer to seal again if they can."
            case .notReleased: "The envelopes have not been released."
            }
        }
    }

    // MARK: - Persistence

    private func saveLogs() {
        var logs: [String: [EstateEvent]] = [:]
        if let estate { logs[estate.id] = ownerEvents }
        for (id, events) in guardedEvents { logs[id] = events }
        EstateLogStore.save(logs, ownerHash: storeHash)
    }

    private func saveEstate() {
        if let estate { EstateStore.save(estate, ownerHash: storeHash) }
    }

    private func saveGuarded() {
        CustodianVault.save(guarded, ownerHash: storeHash)
    }

    private func recomputeAll() {
        if let estate {
            ownerSnapshot = ReleaseFeed.snapshot(events: ownerEvents, ownerHash: ownerHash,
                                                 fallbackPolicy: estate.policy, estateCreatedAt: estate.createdAt,
                                                 timeOf: firstSeen.timeOf)
        }
        for g in guarded {
            // No events yet means nothing to reason about: leave the snapshot
            // absent so the screens say "waiting" rather than "overdue".
            guard let events = guardedEvents[g.estateID], !events.isEmpty else {
                guardedSnapshots[g.estateID] = nil
                continue
            }
            let policy = g.epoch.map { ReleasePolicy(threshold: $0.threshold) } ?? ReleasePolicy(threshold: 1)
            guardedSnapshots[g.estateID] = ReleaseFeed.snapshot(events: events,
                                                                ownerHash: g.ownerHash,
                                                                fallbackPolicy: policy,
                                                                estateCreatedAt: .distantPast,
                                                                timeOf: firstSeen.timeOf)
        }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    // MARK: - State queries

    var now: Date { clock.now }

    var ownerState: ReleaseState? {
        ownerSnapshot.map { Self.shown(ReleaseMachine.state($0, now: clock.now), kind: $0.policy.kind, owner: true) }
    }

    func state(of estateID: String) -> ReleaseState? {
        guardedSnapshots[estateID].map { Self.shown(ReleaseMachine.state($0, now: clock.now), kind: $0.policy.kind, owner: false) }
    }

    /// WHAT A SCREEN SAYS FOR A RULE'S KIND (1.3, PRODUCT.md section 17).
    /// The release machine is unchanged and still gates every button; this
    /// only keeps the words honest. A break glass rule has no quiet time, so
    /// the machine reads it as overdue the moment it is sealed: that is its
    /// resting state, not news, and it is shown as all quiet. A right away
    /// rule has nothing to release: for the person it was written to it is
    /// open, and for the owner it is simply sealed.
    static func shown(_ state: ReleaseState, kind: ReleasePolicy.Kind, owner: Bool) -> ReleaseState {
        kind.shown(state, owner: owner)
    }

    func timeline(of estateID: String) -> ReleaseTimeline? {
        guardedSnapshots[estateID].flatMap { ReleaseMachine.timeline($0, now: clock.now) }
    }

    // MARK: - Directory

    /// Pinned lookups, cached for the session. Throws on a pin mismatch
    /// (KeyPinStore) and on "not found", because for an estate an absent
    /// custodian is an error, not an empty list.
    /// `named` is who this hash belongs to, in the owner's words, so a
    /// failure can say "Karen" instead of eight hex characters. The owner
    /// knows their key holders by name and has never seen a hash.
    private func lookup(_ hash: String, named: String? = nil,
                        forceRefresh: Bool = false) async throws -> (RootIdentity, [DeviceEndorsement]) {
        if !forceRefresh, let cached = directoryCache[hash] { return cached }
        guard let fetched = try await sync.fetchIdentity(credentialIDHash: hash) else {
            let why = await sync.identityAbsence(credentialIDHash: hash)
            throw EngineError.directory(who: who(hash, named: named), why: why)
        }
        directoryCache[hash] = fetched
        return fetched
    }

    /// The best name this engine has for a hash: the one the caller passed,
    /// then the estate's own lists, then the hash as a last resort.
    private func who(_ hash: String, named: String? = nil) -> String {
        if let named, !named.isEmpty { return named }
        if hash == ownerHash { return "your own identity on this phone" }
        if let name = estate?.custodians.first(where: { $0.rootHash == hash })?.displayName, !name.isEmpty {
            return name
        }
        if let name = estate?.recipients.first(where: { $0.rootHash == hash })?.displayName, !name.isEmpty {
            return name
        }
        if let name = guarded.first(where: { $0.ownerHash == hash })?.ownerName, !name.isEmpty {
            return name
        }
        return "the person whose seal starts \(String(hash.prefix(8)))"
    }

    /// Every endorsed, unrevoked device's KEM bundle for an identity.
    private func kemBundles(of hash: String, named: String? = nil) async throws -> [Data] {
        let (root, endorsements) = try await lookup(hash, named: named)
        let bundles = IdentityManager.verifiedDevices(root: root, endorsements: endorsements).map(\.kemBundlePublicKeys)
        // A record exists but lists no usable device. Distinct from "not
        // found", and the fix is different: they open Seal once.
        guard !bundles.isEmpty else {
            throw EngineError.directory(
                who: who(hash, named: named ?? root.displayName),
                why: "that identity has no device Seal can encrypt to. They open Seal once on their phone and sign in, and it repairs itself. A phone that has not signed in since the last update has no key published.")
        }
        return bundles
    }

    // MARK: - Events

    private func sign(_ kind: EstateEvent.Kind, estateID: String, payload: Data = Data(), previous: Data) throws -> EstateEvent {
        guard let deviceKey = identity.deviceKey else { throw EngineError.noDeviceKey }
        return try EstateEventBuilder.make(kind: kind, estateID: estateID, actorHash: ownerHash,
                                           deviceKey: deviceKey, previousDigest: previous,
                                           payload: payload, now: clock.now)
    }

    /// Publish, store locally, then stamp in the background. The kinds that
    /// carry weight in the release machine get a token; the rest do not need
    /// one and a token costs a network round trip and a stored blob.
    private func publish(_ event: EstateEvent, into estateID: String, mine: Bool) async throws {
        try await sync.publishEstateEvent(event)
        if mine {
            ownerEvents = EstateLogStore.merged(ownerEvents, [event])
        } else {
            guardedEvents[estateID] = EstateLogStore.merged(guardedEvents[estateID] ?? [], [event])
        }
        // This phone wrote it: first seen at its own time, no clamp.
        noteSeen([event], at: event.occurredAt)
        saveLogs()
        recomputeAll()
        let stampable: Set<EstateEvent.Kind> = [.heartbeat, .cancellation, .releaseClaimed, .authorization, .released, .epochPublished]
        if stampable.contains(event.kind), !DemoFixtures.isActive {
            Task { await self.stamp(event, estateID: estateID, mine: mine) }
        }
    }

    private func stamp(_ event: EstateEvent, estateID: String, mine: Bool) async {
        guard let token = await TimestampService.stamp(digest: event.digest) else { return }
        var stamped = event
        stamped.timestampToken = token
        try? await sync.attachEstateTimestamp(estateID: estateID, eventID: event.id, token: token)
        if mine {
            ownerEvents = EstateLogStore.merged(ownerEvents, [stamped])
        } else {
            guardedEvents[estateID] = EstateLogStore.merged(guardedEvents[estateID] ?? [], [stamped])
        }
        saveLogs()
        recomputeAll()
    }

    // MARK: - Owner: building the estate

    @discardableResult
    func createEstateIfNeeded() -> Estate {
        if let estate { return estate }
        var fresh = Estate.new(ownerHash: ownerHash, now: clock.now)
        if slot.isDefault {
            // 1.3 (Jason): a new owner's first rule is Break glass, "my
            // people open it together when it's needed", the rule most
            // people want. Only a brand-new set; a stored one keeps its kind.
            fresh.policy = fresh.policy.shaped(as: .breakGlass)
        }
        if slot.startsShort {
            // The short rule. The shortest silence the machine allows, one
            // week of warnings, no grace. The owner can change it.
            fresh.policy.silenceDays = ReleasePolicy.shortRuleSilenceDays
            fresh.policy.warningDays = 7
            fresh.policy.graceDays = 0
        }
        estate = fresh
        saveEstate()
        recomputeAll()
        return fresh
    }

    /// False only for a right away rule, which has no key holders
    /// (PRODUCT.md section 17); callers that go on to a handover check it.
    @discardableResult
    func addCustodian(_ friend: RootIdentity, receiptID: String? = nil) -> Bool {
        var e = createEstateIfNeeded()
        guard !e.opensRightAway else { return false }
        guard !e.custodians.contains(where: { $0.rootHash == friend.credentialIDHash }) else { return true }
        e.custodians.append(Custodian(rootHash: friend.credentialIDHash, displayName: friend.displayName,
                                      addedAt: clock.now, handoverReceiptID: receiptID))
        if e.policy.threshold > e.custodians.count { e.policy.threshold = e.custodians.count }
        // SAFE DEFAULT AT THE MOMENT IT BECOMES A CHOICE. Estate.new starts
        // at a threshold of 1 because with no key holders there is nothing
        // else it could be, and the clamp above only ever lowers it. So an
        // owner who added three people and never opened the rule screen had
        // "any 1 of 3": each of them able to release the whole estate alone,
        // while PRODUCT.md's story, the onboarding and every figure say two
        // of three.
        //
        // One of one is forced and stays. The second key holder is the first
        // moment the threshold is a decision rather than the only option, so
        // that is where the default moves to two. It fires ONLY on that
        // transition, so an owner who then deliberately sets one of two and
        // adds a third keeps their choice.
        if e.custodians.count == 2 && e.policy.threshold == 1 {
            e.policy.threshold = 2
        }
        estate = e; saveEstate(); recomputeAll()
        return true
    }

    func setHandoverReceipt(_ receiptID: String, for custodianHash: String) {
        guard var e = estate, let i = e.custodians.firstIndex(where: { $0.rootHash == custodianHash }) else { return }
        e.custodians[i].handoverReceiptID = receiptID
        estate = e; saveEstate()
    }

    func removeCustodian(_ hash: String) {
        guard var e = estate else { return }
        e.custodians.removeAll { $0.rootHash == hash }
        if e.policy.threshold > e.custodians.count { e.policy.threshold = max(1, e.custodians.count) }
        estate = e; saveEstate(); recomputeAll()
    }

    /// The kind this rule's record already announced, or nil while nothing
    /// has been published. Once anything is out, the kind is fixed
    /// (PRODUCT.md section 17). A rule sealed before `publishedPolicy`
    /// existed has published events but no copy, and it is quiet.
    var sealedKind: ReleasePolicy.Kind? {
        guard let e = estate, e.epochPublished || !ownerEvents.isEmpty else { return nil }
        return e.publishedPolicy?.kind ?? .quiet
    }

    func setPolicy(_ policy: ReleasePolicy) throws {
        var e = createEstateIfNeeded()
        // The kind is chosen once, before the first seal (PRODUCT.md
        // section 17). Changing it later would turn a box people already
        // hold a part of into something else.
        if let sealedKind, sealedKind != policy.kind {
            throw EngineError.notAllowed("This rule was sealed as \"\(sealedKind.label)\". Make a new rule for the other kind.")
        }
        if policy.kind == .rightAway, !e.custodians.isEmpty {
            throw EngineError.notAllowed("A right away rule has no key holders. Remove them from this rule first, or make a new rule.")
        }
        try policy.validate(custodianCount: max(e.custodians.count, 1))
        e.policy = policy
        estate = e; saveEstate(); recomputeAll()
    }

    func addRecipient(_ friend: RootIdentity) {
        var e = createEstateIfNeeded()
        guard !e.recipients.contains(where: { $0.rootHash == friend.credentialIDHash }) else { return }
        e.recipients.append(Recipient(rootHash: friend.credentialIDHash, displayName: friend.displayName))
        estate = e; saveEstate()
    }

    func newEnvelope(for recipientHash: String, title: String) -> Envelope {
        var e = createEstateIfNeeded()
        let order = (e.envelopes(for: recipientHash).map(\.revealOrder).max() ?? 0) + 1
        let env = Envelope.new(recipientHash: recipientHash, title: title, now: clock.now, revealOrder: order)
        e.envelopes.append(env)
        estate = e; saveEstate()
        return env
    }

    /// An envelope for somebody who is not in Seal yet, addressed to a typed
    /// name. See Envelope.draftRecipientName for why this exists.
    func newEnvelope(forName name: String) -> Envelope {
        var e = createEstateIfNeeded()
        let envelope = Envelope.unbound(name: name, title: "For \(name)", now: clock.now)
        e.envelopes.append(envelope)
        estate = e; saveEstate()
        return envelope
    }

    /// The day they meet. The envelope keeps its words, its photos and its
    /// content key, and gains a real recipient, so nothing written is lost
    /// and the next seal picks it up like any other draft.
    func bindEnvelope(_ envelopeID: String, to friend: RootIdentity) {
        addRecipient(friend)
        guard var e = estate, let i = e.envelopes.firstIndex(where: { $0.id == envelopeID }) else { return }
        let hash = friend.credentialIDHash
        // Fall in behind anything already written for this person.
        let order = (e.envelopes(for: hash).map(\.revealOrder).max() ?? 0) + 1
        e.envelopes[i].recipientHash = hash
        e.envelopes[i].draftRecipientName = nil
        e.envelopes[i].revealOrder = order
        e.envelopes[i].updatedAt = clock.now
        e.envelopes[i].sealed = false
        estate = e; saveEstate(); recomputeAll()
    }

    /// After a release, the only way forward (REVIEW.md finding 2): a
    /// fresh estate with a new id, new table keys and a new record, the
    /// rule and the people carried across, the envelopes not. The old
    /// record stays where it is in the directory; this phone stops
    /// keeping it. Export a capsule first if you want the old record.
    func startNewSet() {
        guard let old = estate else { return }
        var fresh = Estate.new(ownerHash: ownerHash, now: clock.now)
        fresh.policy = old.policy
        fresh.custodians = old.custodians
        fresh.recipients = old.recipients
        for envelope in old.envelopes {
            for blob in envelope.allMedia.map(\.blobID) {
                try? FileManager.default.removeItem(at: EstateMediaStore.directory(ownerHash: storeHash).appendingPathComponent(blob))
            }
        }
        estate = fresh
        ownerEvents = []
        ownerSnapshot = nil
        custodiansWithNewPhones = []
        saveEstate()
        saveLogs()
        recomputeAll()
    }

    /// An envelope prepared by a move from another rule (EstateEngines.move):
    /// a fresh id and content key, the words carried over, the media
    /// re-attached by the caller. The recipient comes along if this rule
    /// did not know them yet.
    func adopt(_ envelope: Envelope, recipient: Recipient?) {
        var e = createEstateIfNeeded()
        if let recipient, !e.recipients.contains(where: { $0.rootHash == recipient.rootHash }) {
            e.recipients.append(recipient)
        }
        var env = envelope
        if env.isAddressed {
            env.revealOrder = (e.envelopes(for: env.recipientHash).map(\.revealOrder).max() ?? 0) + 1
        }
        env.sealed = false
        env.updatedAt = clock.now
        e.envelopes.append(env)
        estate = e; saveEstate()
    }

    /// After an envelope moved out: if this rule was ever sealed, its key
    /// tables still list the envelope and must be published again without
    /// it. Nothing else changes.
    func markTablesStale() {
        guard var e = estate, e.epochPublished else { return }
        e.tablesStale = true
        estate = e; saveEstate()
    }

    /// Any edit un-seals the envelope so the next seal republishes it.
    func updateEnvelope(_ envelope: Envelope) {
        guard var e = estate, let i = e.envelopes.firstIndex(where: { $0.id == envelope.id }) else { return }
        // Opened and closed with nothing changed: the stored copy stays as
        // it is, sealed or not. Only the secret dates are taken, which are
        // the owner's own and never cost a re-seal (confirmSecret). Before
        // this, every Done un-sealed the envelope, so just reading one put
        // the Seal button back on the home screen (TestFlight, 2026-10-17).
        // The stored copy wins on purpose: attachMedia writes to it directly
        // while the editor is open, so it can be newer than the editor's.
        if e.envelopes[i].sealsSameAs(envelope) {
            var kept = e.envelopes[i]
            kept.secretConfirmations = envelope.secretConfirmations
            kept.stampNewSecrets(now: clock.now)
            guard kept != e.envelopes[i] else { return }
            e.envelopes[i] = kept
            estate = e; saveEstate()
            return
        }
        var updated = envelope
        updated.updatedAt = clock.now
        updated.sealed = false
        updated.stampNewSecrets(now: clock.now)
        e.envelopes[i] = updated
        estate = e; saveEstate()
    }

    /// "Still right." Records the date on the owner's copy and nothing
    /// else: not `updatedAt`, not `sealed`, not the payload. This is the
    /// one write to an envelope that must never cost a re-seal.
    func confirmSecret(envelopeID: String, key: String) {
        guard var e = estate, let i = e.envelopes.firstIndex(where: { $0.id == envelopeID }) else { return }
        e.envelopes[i].secretConfirmations[key] = clock.now
        estate = e; saveEstate()
    }

    /// Every secret on this phone, for the review list.
    var allSecrets: [(envelope: Envelope, card: SealedCard)] {
        (estate?.envelopes ?? []).flatMap { envelope in envelope.secrets.map { (envelope, $0) } }
    }

    /// A new reveal order for one person's envelopes, given as ids top to
    /// bottom. Only an envelope whose place actually changed is touched, and
    /// touching it marks it unsealed, because the order travels in the key
    /// table and the next seal must publish it.
    func reorderEnvelopes(_ orderedIDs: [String]) {
        guard var e = estate else { return }
        var changed = false
        for (position, id) in orderedIDs.enumerated() {
            guard let i = e.envelopes.firstIndex(where: { $0.id == id }) else { continue }
            if e.envelopes[i].revealOrder != position {
                e.envelopes[i].revealOrder = position
                e.envelopes[i].updatedAt = clock.now
                e.envelopes[i].sealed = false
                changed = true
            }
        }
        if changed { estate = e; saveEstate() }
    }

    func removeEnvelope(_ id: String) {
        guard var e = estate else { return }
        if let env = e.envelopes.first(where: { $0.id == id }) {
            for blob in env.allMedia.map(\.blobID) {
                try? FileManager.default.removeItem(at: EstateMediaStore.directory(ownerHash: storeHash).appendingPathComponent(blob))
            }
        }
        e.envelopes.removeAll { $0.id == id }
        estate = e; saveEstate()
    }

    /// Encrypts media under the envelope's content key and stores the
    /// ciphertext locally. The blob goes to CloudKit at the next seal.
    func attachMedia(_ plaintext: Data, kind: MediaItem.Kind, to envelopeID: String, fileName: String? = nil) throws -> MediaItem {
        guard var e = estate, let i = e.envelopes.firstIndex(where: { $0.id == envelopeID }) else { throw EngineError.noEstate }
        let blobID = UUID().uuidString
        let ciphertext = try EstateKeyHierarchy.sealContent(plaintext, contentKey: e.envelopes[i].contentKey,
                                                            estateID: e.id, blobID: blobID)
        try EstateMediaStore.write(ciphertext, blobID: blobID, ownerHash: storeHash)
        var item = MediaItem(blobID: blobID, kind: kind, sha256: Data(SHA256.hash(data: plaintext)),
                             byteCount: plaintext.count, localName: blobID)
        item.fileName = kind == .file ? fileName : nil
        switch kind {
        case .photo: e.envelopes[i].photos.append(item)
        case .voice: e.envelopes[i].voiceNote = item
        case .video: e.envelopes[i].videoNote = item
        case .file: e.envelopes[i].files.append(item)
        }
        e.envelopes[i].sealed = false
        e.envelopes[i].updatedAt = clock.now
        estate = e; saveEstate()
        return item
    }

    /// Decrypts a local media blob for the owner's own preview.
    func mediaPlaintext(_ item: MediaItem, in envelope: Envelope) -> Data? {
        guard let estate, let ciphertext = EstateMediaStore.read(blobID: item.blobID, ownerHash: storeHash) else { return nil }
        return try? EstateKeyHierarchy.openContent(ciphertext, contentKey: envelope.contentKey, estateID: estate.id, blobID: item.blobID)
    }

    // MARK: - Owner: sealing and publishing

    /// The whole publish, in order: look everybody up, blobs, tables, the
    /// new epoch (if needed, KeySwitch.swift), the vault statement, invites.
    /// Safe to run again after a failure, and a failure at any step leaves
    /// what was sealed before still openable.
    func sealAndPublish() async throws {
        // A background refresh of recipient wraps writes table blobs too
        // (coverNewRecipientDevices). If one is in flight, let it land
        // first: one written after this seal's own tables, at the old epoch,
        // would replace a new-epoch table with one the released key cannot
        // open. Waited for here, before the estate is read, so the copy
        // below includes whatever it recorded.
        if let running = recipientWrapTask { await running.value }
        guard var e = estate else { throw EngineError.noEstate }
        // REVIEW.md finding 2: once the Estate Key is out, a recipient who
        // opened their table holds its key, and anything sealed into the
        // same table afterwards is theirs to read at once. So a released
        // set never seals again; the owner starts a new set. The same goes
        // for a key that was published WITHOUT an earned release (audit C1):
        // the phones will not open for it, but the key is public all the same.
        guard ownerSnapshot?.releasedAt == nil else {
            throw EngineError.notAllowed("These envelopes have been released and cannot be sealed again. Start a new set.")
        }
        guard ownerSnapshot?.keyPublishedAt == nil else {
            throw EngineError.notAllowed("The key for this set was published without a proper release, so nothing more can be sealed into it. Start a new set.")
        }
        guard let mine = identity.kemPrivateBundle else { throw EngineError.noDeviceKey }
        // The kind is fixed by the first seal (PRODUCT.md section 17): a box
        // of keys never turns from one kind into another under people who
        // already hold a part of it. setPolicy refuses this too.
        if let sealedKind, sealedKind != e.policy.kind {
            throw EngineError.notAllowed("This rule was sealed as \"\(sealedKind.label)\". Make a new rule for the other kind.")
        }
        let rightAway = e.opensRightAway
        try e.policy.validate(custodianCount: e.custodians.count)
        isWorking = true
        defer { isWorking = false }
        lastError = nil

        let ownerBundles = try await kemBundles(of: ownerHash, named: "your own identity on this phone")
        var previous = EstateLogStore.headDigest(ownerEvents)

        if ownerEvents.isEmpty {
            let body = try EstateEvent.encodeBody(EstateCreatedBody(policy: e.policy, createdAtEpoch: RecordEvent.epochSeconds(e.createdAt)))
            let created = try sign(.estateCreated, estateID: e.id, payload: body, previous: previous)
            try await publish(created, into: e.id, mine: true)
            previous = created.digest
            e.publishedPolicy = e.policy
            estate = e; saveEstate()
        }

        // 1. The epoch. A right away rule has none: no Estate Key, no
        //    shares, nobody to release anything (PRODUCT.md section 17).
        let estateKey: Data?
        var rotating = false
        if rightAway {
            estateKey = nil
        } else {
            // A key holder on a new phone is the same person with a share they
            // cannot open, so it forces a fresh epoch exactly as a new person
            // would. The check is by directory record, not by the stale list, so
            // it is done again here rather than trusting what refreshOwner saw.
            // The material this estate says it published must actually be
            // there. It is not when the estate was sealed against the OTHER
            // CloudKit environment (an Xcode build talks to Development, a
            // TestFlight build to Production, and the keychain is shared, see
            // GOTCHAS "Environments"), or when a blob went missing. Either way
            // the owner still holds the working copy, so the honest repair is a
            // fresh epoch, not an error the person cannot act on. A network
            // failure still throws from fetchEstateBlob and is not mistaken
            // for a missing blob.
            var publishedMaterial: EpochKeyMaterial?
            if !e.needsNewEpoch {
                if let data = try await sync.fetchEstateBlob(name: EstateNames.epochBlob(e.id, e.epoch)),
                   let material = try? JSONDecoder().decode(EpochKeyMaterial.self, from: data) {
                    publishedMaterial = material
                } else {
                    Self.log.error("seal: epoch \(e.epoch, privacy: .public) material is missing from this environment; rotating")
                }
            }
            // Tables left by a seal that stopped mean its key may be live after
            // all (only the reply was lost), so the next seal makes a newer one.
            if !e.needsNewEpoch, custodiansWithNewPhones.isEmpty, e.retiredTableIDs.isEmpty, let material = publishedMaterial {
                estateKey = try EstateKeyHierarchy.openEstateKeyAsOwner(material, mine: mine)
            } else {
                rotating = true
                estateKey = EstateCrypto.randomKey()
            }
        }

        // Everybody is looked up before anything is uploaded, so a person
        // who cannot be found stops the seal while nothing has changed.
        let recipientHashes = Set(e.addressedEnvelopes.map(\.recipientHash)).sorted()
        var recipientBundles: [String: [Data]] = [:]
        for hash in recipientHashes {
            recipientBundles[hash] = try await kemBundles(of: hash, named: e.recipients.first { $0.rootHash == hash }?.displayName)
        }
        var custodians: [EstateKeyHierarchy.Custodian] = []
        var custodianKeys: [Data] = []
        if rotating {
            for c in e.custodians {
                custodians.append(.init(hash: c.rootHash, kemBundles: try await kemBundles(of: c.rootHash, named: c.displayName)))
                custodianKeys.append(try await lookup(c.rootHash, named: c.displayName).0.publicKey)
            }
        }
        // A new key goes with a full upload. The old material may be missing
        // because this is the other CloudKit environment, and then the
        // letters are missing there too.
        if rotating { for i in e.envelopes.indices { e.envelopes[i].sealed = false } }
        // From here to the last invite, this rule asks to be sealed again.
        e.tablesStale = true
        estate = e; saveEstate()

        // 2. Blobs for every unsealed envelope. `isAddressed` skips the ones
        //    written for somebody who is not in Seal yet: publishing their
        //    content would put a blob in CloudKit that no key table ever
        //    names and nobody could ever open. Media before the letter that
        //    names it, because a re-seal replaces the letter in place.
        for i in e.envelopes.indices where !e.envelopes[i].sealed && e.envelopes[i].isAddressed {
            var env = e.envelopes[i]
            let payloadBlobID = env.payloadBlobID ?? UUID().uuidString
            let payload = try EstateEvent.encodeBody(env.payload)
            let sealed = try EstateKeyHierarchy.sealContent(payload, contentKey: env.contentKey, estateID: e.id, blobID: payloadBlobID)
            for item in env.allMedia {
                let name = EstateNames.contentBlob(e.id, item.blobID)
                guard let ciphertext = EstateMediaStore.read(blobID: item.blobID, ownerHash: storeHash) else {
                    // Not readable here (a locked phone, or a lost file). Fine
                    // if an earlier seal stored it. Never sealed without it.
                    if try await sync.fetchEstateBlob(name: name) != nil { continue }
                    throw EngineError.notReady("A photo, recording or file in \"\(env.title)\" could not be read, so that letter was not sealed. Keep this phone unlocked and seal again. If it happens again, remove that item from the letter and add it back.")
                }
                try await sync.saveEstateBlob(ciphertext, name: name)
            }
            try await sync.saveEstateBlob(sealed, name: EstateNames.contentBlob(e.id, payloadBlobID))
            env.payloadBlobID = payloadBlobID
            env.sealed = true
            e.envelopes[i] = env
            estate = e; saveEstate()
        }

        // 3. One key table per recipient with envelopes. Under a new key each
        //    gets a new id, so the old table stays until the key is live.
        var epoch = e.epoch
        if rotating {
            // A number whose material is already up belongs to a seal that
            // stopped, and may even be live if only the reply was lost.
            repeat { epoch += 1 } while try await sync.fetchEstateBlob(name: EstateNames.epochBlob(e.id, epoch)) != nil
        }
        var tableKeys = e.tableKeys
        var tables: [RecipientTableWrap] = []
        for hash in recipientHashes {
            let record = (rotating ? nil : tableKeys[hash])
                ?? Estate.TableKeyRecord(tableID: UUID().uuidString, tableKey: EstateCrypto.randomKey())
            tableKeys[hash] = record
            let bundles = recipientBundles[hash] ?? []
            if let estateKey {
                tables.append(try EstateKeyHierarchy.wrapTable(e.keyTable(for: hash), tableID: record.tableID,
                                                               tableKey: record.tableKey, estateID: e.id, epoch: epoch,
                                                               estateKey: estateKey, ownerBundles: ownerBundles,
                                                               recipientBundles: bundles))
            } else {
                // Right away: the Table Key straight to the recipient.
                tables.append(try EstateKeyHierarchy.wrapTableDirect(e.keyTable(for: hash), tableID: record.tableID,
                                                                     tableKey: record.tableKey, estateID: e.id,
                                                                     ownerBundles: ownerBundles, recipientBundles: bundles))
            }
        }
        let tableIDs = tables.map(\.tableID).sorted()
        let allBlobs = e.addressedEnvelopes.flatMap(\.blobIDs).sorted().joined(separator: "\n")
        let blobCommitment = Data(SHA256.hash(data: Data(allBlobs.utf8)))
        var listed: [String]?
        if rotating, let estateKey {
            let material = try EstateKeyHierarchy.makeEpoch(estateID: e.id, epoch: epoch, estateKey: estateKey,
                                                            ownerBundles: ownerBundles, custodians: custodians,
                                                            threshold: e.policy.threshold)
            let materialData = try EstateEvent.encodeBody(material)
            let body = EpochBody(epoch: epoch, threshold: e.policy.threshold,
                                 custodianHashes: e.custodians.map(\.rootHash),
                                 custodianPublicKeys: custodianKeys,
                                 shareCommitments: material.custodianShares.map(\.commitment),
                                 estateKeyCommitment: material.estateKeyCommitment,
                                 materialDigest: Data(SHA256.hash(data: materialData)))
            let keep = e.publishedTableIDs + e.retiredTableIDs
            // Remembered before they go up, so a seal that stops leaves
            // nothing behind that a later one does not know about.
            e.retiredTableIDs += tableIDs
            estate = e; saveEstate()
            for step in try KeySwitch.steps(estateID: e.id, material: materialData, body: body, tables: tables, keep: keep) {
                switch step {
                case .save(let data, let name):
                    try await sync.saveEstateBlob(data, name: name)
                case .list(let ids):
                    let vault = VaultBody(blobCommitment: blobCommitment, tableIDs: ids)
                    let event = try sign(.vaultUpdated, estateID: e.id, payload: try EstateEvent.encodeBody(vault), previous: previous)
                    try await publish(event, into: e.id, mine: true)
                    previous = event.digest
                    listed = ids
                case .goLive(let body):
                    let event = try sign(.epochPublished, estateID: e.id, payload: try EstateEvent.encodeBody(body), previous: previous)
                    try await publish(event, into: e.id, mine: true)
                    previous = event.digest
                }
            }
            e.epoch = epoch
            e.epochPublished = true
            e.publishedCustodianHashes = e.custodians.map(\.rootHash)
            e.publishedThreshold = e.policy.threshold
            e.publishedCustodianDevices = Dictionary(custodians.map { ($0.hash, Estate.deviceDigests($0.kemBundles)) },
                                                     uniquingKeysWith: { first, _ in first })
            custodiansWithNewPhones = []
            e.retiredTableIDs = keep
        } else {
            // Same key, or none: each table is replaced whole, in place.
            for table in tables {
                try await sync.saveEstateBlob(try EstateEvent.encodeBody(table), name: EstateNames.tableBlob(e.id, table.tableID))
            }
        }
        e.tableKeys = tableKeys
        // The devices each table now opens on, so a later refresh can tell
        // when the recipient endorses another (coverNewRecipientDevices).
        e.publishedRecipientDevices = recipientBundles.mapValues { Estate.deviceDigests($0) }
        estate = e; saveEstate()

        // 3b. The rule, whenever it changed since it was last announced. The
        //     threshold also travels in the epoch statement; the days do not.
        if e.publishedPolicy != e.policy {
            let body = try EstateEvent.encodeBody(PolicyBody(policy: e.policy))
            let event = try sign(.policyChanged, estateID: e.id, payload: body, previous: previous)
            try await publish(event, into: e.id, mine: true)
            previous = event.digest
            e.publishedPolicy = e.policy
            estate = e; saveEstate()
        }

        // 4. The vault statement, unless the switch above already listed
        //    exactly these tables.
        if listed != tableIDs {
            let vault = VaultBody(blobCommitment: blobCommitment, tableIDs: tableIDs)
            let vaultEvent = try sign(.vaultUpdated, estateID: e.id, payload: try EstateEvent.encodeBody(vault), previous: previous)
            try await publish(vaultEvent, into: e.id, mine: true)
        }
        e.publishedTableIDs = tableIDs
        // For a right away rule this is the only thing that marks it sealed,
        // and every screen that asks "has this been sealed" reads it.
        if rightAway { e.epochPublished = true }
        estate = e; saveEstate()

        // 4b. Nothing lists the old tables now. They go, so a key holder who
        //     was removed cannot use an old key on them. One that will not
        //     go stays on the list for the next seal.
        var left: [String] = []
        for id in Set(e.retiredTableIDs).subtracting(tableIDs) {
            do { try await sync.deleteEstateBlob(name: EstateNames.tableBlob(e.id, id)) } catch { left.append(id) }
        }
        e.retiredTableIDs = left
        estate = e; saveEstate()

        // 5. Invites, and a heartbeat so the clock starts from now.
        // A rule that is not the default names itself in the invite, so the
        // key holder's phone shows "Nathan (Sooner)" beside "Nathan".
        let myName = slot.ownerLabel(identity.rootIdentity?.displayName ?? "")
        for c in e.custodians {
            try await sync.publishEstateInvite(EstateInvite(estateID: e.id, ownerHash: ownerHash, ownerName: myName, role: .custodian),
                                               to: c.rootHash,
                                               addresseeBundles: try await kemBundles(of: c.rootHash, named: c.displayName))
        }
        for r in recipientHashes {
            try await sync.publishEstateInvite(EstateInvite(estateID: e.id, ownerHash: ownerHash, ownerName: myName, role: .recipient),
                                               to: r,
                                               addresseeBundles: try await kemBundles(
                                                of: r, named: e.recipients.first { $0.rootHash == r }?.displayName))
        }
        e.publishedInviteDevices = e.publishedRecipientDevices
        e.tablesStale = false
        estate = e; saveEstate()
        await sync.ensureEstateSubscription(estateID: e.id)
        await heartbeat()
    }

    // MARK: - Owner: leaving Seal (DepartureRules.swift)

    /// Called by the delete screen BEFORE the tombstone and the wipe. One
    /// signed entry saying what the owner chose, then, when they chose to
    /// cancel, every sealed blob this account uploaded is removed so the
    /// envelopes cannot be opened by anybody, whatever app they run.
    /// Returns how many blobs could not be removed (0 when keeping).
    /// Local state is not touched: the caller wipes it next.
    @discardableResult
    func announceDeparture(keepEnvelopes: Bool) async throws -> Int {
        guard let e = estate, !ownerEvents.isEmpty, !DemoFixtures.isActive else { return 0 }
        let body = try EstateEvent.encodeBody(DepartureBody(keepEnvelopes: keepEnvelopes,
                                                            departedAtEpoch: RecordEvent.epochSeconds(clock.now)))
        let event = try sign(.ownerDeparted, estateID: e.id, payload: body,
                             previous: EstateLogStore.headDigest(ownerEvents))
        // Straight to the directory, not `publish`: that saves the local log,
        // and a background stamp finishing after the wipe would write the
        // log back into the keychain. The stamp is awaited here instead.
        try await sync.publishEstateEvent(event)
        if let token = await TimestampService.stamp(digest: event.digest) {
            try? await sync.attachEstateTimestamp(estateID: e.id, eventID: event.id, token: token)
        }
        guard !keepEnvelopes else { return 0 }
        var names: Set<String> = []
        if e.epoch >= 1 {
            for n in 1...e.epoch { names.insert(EstateNames.epochBlob(e.id, n)) }
        }
        for id in e.publishedTableIDs + e.retiredTableIDs { names.insert(EstateNames.tableBlob(e.id, id)) }
        for record in e.tableKeys.values { names.insert(EstateNames.tableBlob(e.id, record.tableID)) }
        for blob in e.addressedEnvelopes.flatMap(\.blobIDs) { names.insert(EstateNames.contentBlob(e.id, blob)) }
        var failed = 0
        for name in names {
            do { try await sync.deleteEstateBlob(name: name) }
            catch {
                failed += 1
                Self.log.error("departure: could not remove \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return failed
    }

    /// Key holder side: the owner's signed "cancel" stops every step.
    private func refuseIfCancelled(_ g: GuardedEstate) throws {
        let events = guardedEvents[g.estateID] ?? []
        guard DepartureRules.openingAllowed(events: events, ownerHash: g.ownerHash) else {
            let name = g.ownerName.isEmpty ? "The owner" : g.ownerName
            throw EngineError.notAllowed("\(name) cancelled these envelopes when they deleted their Seal account. They can never be opened.")
        }
    }

    /// What the owner decided when they left, if they have.
    func departure(of estateID: String) -> DepartureRules.Departure? {
        guard let g = guarded.first(where: { $0.estateID == estateID }) else { return nil }
        return DepartureRules.departure(events: guardedEvents[estateID] ?? [], ownerHash: g.ownerHash)
    }

    // MARK: - Owner: the heartbeat and the cancel

    /// Called on every launch and foreground. One signed line: "I am here."
    /// If a claim is live it ALSO posts a cancellation, so custodians see
    /// the word rather than inferring it. Never needs the hardware key.
    func heartbeat() async {
        guard let e = estate, e.epochPublished, !DemoFixtures.isActive else { return }
        await refreshOwner()
        do {
            var previous = EstateLogStore.headDigest(ownerEvents)
            if let snapshot = ownerSnapshot, ReleaseMachine.ownerCanCancel(snapshot, now: clock.now) {
                let body = try EstateEvent.encodeBody(CancellationBody(claimID: snapshot.claim?.id))
                let cancel = try sign(.cancellation, estateID: e.id, payload: body, previous: previous)
                try await publish(cancel, into: e.id, mine: true)
                previous = cancel.digest
            }
            let hb = try sign(.heartbeat, estateID: e.id, previous: previous)
            try await publish(hb, into: e.id, mine: true)
            shareCheckIn()
        } catch {
            lastError = error.localizedDescription
            Self.log.error("heartbeat: \(error.localizedDescription, privacy: .public)")
        }
        // After the line that matters most, never before it.
        await coverNewRecipientDevices()
    }

    // MARK: - Owner: wrapping to a recipient's new device

    /// A RECIPIENT WHO ENDORSES ANOTHER DEVICE AFTER THE LAST SEAL (a new
    /// iPhone, a sponsored key's virtual device, in 1.2 a browser) holds
    /// nothing that device can open: their table's release wraps were made
    /// for the devices the directory listed at that seal (EstateKeys.swift).
    /// If the owner is gone by then, nobody can ever fix it. So while the
    /// owner is alive and opening the app, this phone notices and fixes it.
    ///
    /// The fix is the small one. The table ciphertext and the owner wraps
    /// stay exactly as published; only `releaseWraps` is made again, at the
    /// SAME epoch, under the SAME Estate Key, to the recipient's current
    /// verified devices (`EstateKeyHierarchy.rewrap` with the epoch it
    /// already has). That publishes nothing the owner has not already
    /// sealed: unsealed drafts and an unannounced rule change stay waiting
    /// for the Seal button. It needs no key tap, because the owner's own
    /// device key opens the Estate Key and the Table Key, so it runs quietly
    /// and writes one line to the log.
    ///
    /// Key holders are NOT done here. A share cannot be rewrapped by the
    /// owner, who never keeps one; the repair is a new epoch, which the seal
    /// already does when `custodiansWithNewPhones` is not empty. That seal
    /// also publishes every waiting draft, so it is never run behind the
    /// owner's back: the Keys tab says so and OwnerNotices posts a line.
    ///
    /// Cheap when nothing changed: one fresh directory read per recipient,
    /// compared against `publishedRecipientDevices`, and nothing fetched or
    /// written unless the two differ. Only devices that pass the same
    /// endorsement check the seal uses are wrapped to (`verifiedDevices`
    /// through the pinned `lookup`). Never for an estate this identity does
    /// not own, never in the demo, never once a key has been published or
    /// a release has happened (the same two guards as `sealAndPublish`),
    /// and never while a seal is running.
    func coverNewRecipientDevices() async {
        if let running = recipientWrapTask {
            await running.value
            return
        }
        let task = Task { await self.wrapToNewRecipientDevices() }
        recipientWrapTask = task
        await task.value
        recipientWrapTask = nil
    }

    private func wrapToNewRecipientDevices() async {
        guard !DemoFixtures.isActive, !isWorking,
              let e = estate, e.ownerHash == ownerHash, e.epochPublished, !e.publishedTableIDs.isEmpty,
              ownerSnapshot?.releasedAt == nil, ownerSnapshot?.keyPublishedAt == nil,
              let mine = identity.kemPrivateBundle else { return }

        // Who has a published table, and which devices the directory vouches
        // for now. The owner keeps the recipient for each table in
        // `tableKeys`; the published table names nobody.
        let publishedTables = Set(e.publishedTableIDs)
        var currentBundles: [String: [Data]] = [:]
        for (recipientHash, record) in e.tableKeys where publishedTables.contains(record.tableID) {
            guard let found = try? await lookup(recipientHash, forceRefresh: true) else { continue }
            let bundles = IdentityManager.verifiedDevices(root: found.0, endorsements: found.1).map(\.kemBundlePublicKeys)
            if !bundles.isEmpty { currentBundles[recipientHash] = bundles }
        }
        // The invite is how a phone learns the envelopes exist, and it opens
        // only on the devices it was made for. Tracked apart from the tables:
        // until 1.4 a new phone got its table and never an invite.
        let myName = slot.ownerLabel(identity.rootIdentity?.displayName ?? "")
        for recipientHash in Estate.recipientsNeedingWraps(published: e.publishedInviteDevices,
                                                           current: currentBundles.mapValues { Estate.deviceDigests($0) }) {
            guard let bundles = currentBundles[recipientHash] else { continue }
            do {
                try await sync.publishEstateInvite(EstateInvite(estateID: e.id, ownerHash: ownerHash, ownerName: myName, role: .recipient),
                                                   to: recipientHash, addresseeBundles: bundles)
                guard !isWorking, var latest = estate, latest.id == e.id else { return }
                latest.publishedInviteDevices[recipientHash] = Estate.deviceDigests(bundles)
                estate = latest
                saveEstate()
            } catch {
                Self.log.error("recipient invites: \(error.localizedDescription, privacy: .public)")
            }
        }
        let due = Estate.recipientsNeedingWraps(published: e.publishedRecipientDevices,
                                                current: currentBundles.mapValues { Estate.deviceDigests($0) })
        guard !due.isEmpty else { return }

        // A right away rule has no Estate Key: only the direct wraps are
        // made again, to the devices the directory vouches for now, and the
        // table and the owner wraps stay as published (PRODUCT.md section 17).
        if e.opensRightAway {
            var covered = 0
            for recipientHash in due {
                guard let record = e.tableKeys[recipientHash], let bundles = currentBundles[recipientHash] else { continue }
                do {
                    guard let data = try await sync.fetchEstateBlob(name: EstateNames.tableBlob(e.id, record.tableID)),
                          let wrap = try? JSONDecoder().decode(RecipientTableWrap.self, from: data),
                          wrap.tableID == record.tableID, wrap.opensRightAway,
                          let ownerKey = try? EstateKeyHierarchy.openTableKeyAsOwner(wrap, estateID: e.id, mine: mine),
                          ownerKey == record.tableKey else {
                        Self.log.error("recipient wraps: a right away table did not match this phone's copy; left for the next seal")
                        continue
                    }
                    let updated = try EstateKeyHierarchy.rewrapDirect(wrap, tableKey: record.tableKey, estateID: e.id,
                                                                      recipientBundles: bundles)
                    guard !isWorking, let live = estate, live.id == e.id,
                          live.tableKeys[recipientHash]?.tableID == record.tableID else { return }
                    try await sync.saveEstateBlob(try EstateEvent.encodeBody(updated),
                                                  name: EstateNames.tableBlob(e.id, record.tableID))
                    guard var latest = estate, latest.id == e.id else { return }
                    latest.publishedRecipientDevices[recipientHash] = Estate.deviceDigests(bundles)
                    estate = latest
                    saveEstate()
                    covered += 1
                } catch {
                    Self.log.error("recipient wraps: \(error.localizedDescription, privacy: .public)")
                }
            }
            if covered > 0 {
                Self.log.info("recipient wraps: \(covered, privacy: .public) right away table(s) now open on every device their recipient has endorsed")
            }
            return
        }

        do {
            // The Estate Key of the published epoch, opened with this phone's
            // own key. Missing material is the seal's problem to repair (it
            // rotates); here it just means "not now".
            guard let materialData = try await sync.fetchEstateBlob(name: EstateNames.epochBlob(e.id, e.epoch)),
                  let material = try? JSONDecoder().decode(EpochKeyMaterial.self, from: materialData) else {
                Self.log.error("recipient wraps: epoch \(e.epoch, privacy: .public) material not found; left for the next seal")
                return
            }
            let estateKey = try EstateKeyHierarchy.openEstateKeyAsOwner(material, mine: mine)
            var covered = 0
            for recipientHash in due {
                guard let record = e.tableKeys[recipientHash], let bundles = currentBundles[recipientHash] else { continue }
                // The published table must be this estate's, at this epoch,
                // and open with this phone's own key to the Table Key the
                // owner holds. Anything else (a seal stopped half way and
                // left a table on the old epoch, a table from the other
                // CloudKit environment) is left alone for the next seal,
                // which rewrites every table anyway.
                guard let data = try await sync.fetchEstateBlob(name: EstateNames.tableBlob(e.id, record.tableID)),
                      let wrap = try? JSONDecoder().decode(RecipientTableWrap.self, from: data),
                      wrap.tableID == record.tableID, wrap.epoch == e.epoch,
                      let ownerKey = try? EstateKeyHierarchy.openTableKeyAsOwner(wrap, estateID: e.id, mine: mine),
                      ownerKey == record.tableKey else {
                    Self.log.error("recipient wraps: a published table did not match this phone's copy; left for the next seal")
                    continue
                }
                let updated = try EstateKeyHierarchy.rewrap(wrap, tableKey: record.tableKey, estateID: e.id,
                                                            newEpoch: wrap.epoch, newEstateKey: estateKey,
                                                            recipientBundles: bundles)
                // Checked again after every wait: a new set, a new epoch or a
                // seal in progress means this copy is out of date.
                guard !isWorking, let live = estate, live.id == e.id, live.epoch == e.epoch, live.epochPublished,
                      live.tableKeys[recipientHash]?.tableID == record.tableID else { return }
                try await sync.saveEstateBlob(try EstateEvent.encodeBody(updated),
                                              name: EstateNames.tableBlob(e.id, record.tableID))
                guard var latest = estate, latest.id == e.id else { return }
                latest.publishedRecipientDevices[recipientHash] = Estate.deviceDigests(bundles)
                estate = latest
                saveEstate()
                covered += 1
            }
            if covered > 0 {
                Self.log.info("recipient wraps: \(covered, privacy: .public) table(s) now open on every device their recipient has endorsed")
            }
        } catch {
            Self.log.error("recipient wraps: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The two numbers the widget may know (CheckInShared): when the last
    /// heartbeat landed and the silence limit. Nothing else leaves the
    /// engine this way.
    private func shareCheckIn() {
        // The widget shows the default rule, the long one.
        // Only when that rule has a silence to count down (1.3): a default
        // rule turned into break glass or right away leaves the widget alone.
        guard slot.isDefault, let e = estate, e.policy.kind == .quiet, let snapshot = ownerSnapshot else { return }
        CheckInShared.record(lastCheckIn: snapshot.silenceAnchor, silenceDays: e.policy.silenceDays)
    }

    /// The explicit "stop this" button. Same as a heartbeat, but the owner
    /// asked for it by name.
    func cancelClaim() async throws {
        guard let e = estate else { throw EngineError.noEstate }
        await refreshOwner()
        guard let snapshot = ownerSnapshot, ReleaseMachine.ownerCanCancel(snapshot, now: clock.now) else {
            throw EngineError.notAllowed("There is no claim to stop.")
        }
        let body = try EstateEvent.encodeBody(CancellationBody(claimID: snapshot.claim?.id))
        let cancel = try sign(.cancellation, estateID: e.id, payload: body, previous: EstateLogStore.headDigest(ownerEvents))
        try await publish(cancel, into: e.id, mine: true)
        let hb = try sign(.heartbeat, estateID: e.id, previous: cancel.digest)
        try await publish(hb, into: e.id, mine: true)
        shareCheckIn()
    }

    func refreshOwner() async {
        guard let e = estate, !DemoFixtures.isActive else { return }
        do {
            let fetched = try await sync.fetchEstateEvents(estateID: e.id)
            var directory = EstateLogVerifier.Directory(identities: [:])
            directory.identities[ownerHash] = try await lookup(ownerHash, forceRefresh: true)
            // Fresh, not cached, for the custodians too: the one thing this
            // loop now watches for is a phone that changed since last time.
            var newPhones: [Custodian] = []
            for c in e.custodians {
                guard let found = try? await lookup(c.rootHash, forceRefresh: true) else { continue }
                directory.identities[c.rootHash] = found
                // Compare the phones their share was wrapped to against the
                // phones the directory vouches for now. A phone that is gone
                // held a share nobody can use; a phone that is new holds
                // none. Either way the fix is one more seal. Nothing recorded
                // means the estate predates the record, and says nothing.
                if let recorded = e.publishedCustodianDevices[c.rootHash] {
                    let current = Estate.deviceDigests(
                        IdentityManager.verifiedDevices(root: found.0, endorsements: found.1).map(\.kemBundlePublicKeys))
                    if current != recorded { newPhones.append(c) }
                }
            }
            custodiansWithNewPhones = newPhones
            let admitted = EstateLogVerifier.admitted(fetched, ownerHash: ownerHash,
                                                      custodianHashes: Set(e.custodians.map(\.rootHash)),
                                                      directory: directory)
            ownerEvents = EstateLogVerifier.recheckedTaps(EstateLogStore.merged(ownerEvents, admitted), directory: directory)
            noteSeen(admitted, at: clock.now)
            saveLogs()
            recomputeAll()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Custodian and recipient: keeping up

    /// Invites, then every guarded estate. Called on launch, foreground, and
    /// every push.
    func refreshGuarded() async {
        guard !DemoFixtures.isActive, !identity.kemPrivateBundles.isEmpty else { return }
        // Every bundle this phone can open with: its own, and a sponsored
        // identity's virtual device (SponsoredKey). An invite wrapped to
        // the virtual device before this phone existed opens with the
        // second; one wrapped after this phone signed in opens with the first.
        var found: [EstateInvite] = []
        for mine in identity.kemPrivateBundles {
            if let invites = try? await sync.fetchEstateInvites(myHash: ownerHash, mine: mine) {
                for invite in invites where !found.contains(where: { $0.estateID == invite.estateID && $0.role == invite.role }) {
                    found.append(invite)
                }
            }
        }
        if !found.isEmpty {
            for invite in found {
                if let i = guarded.firstIndex(where: { $0.estateID == invite.estateID }) {
                    guarded[i].roles.insert(invite.role)
                    guarded[i].ownerName = invite.ownerName
                } else {
                    guarded.append(GuardedEstate(estateID: invite.estateID, ownerHash: invite.ownerHash,
                                                 ownerName: invite.ownerName, roles: [invite.role],
                                                 epoch: nil, epochEventDigest: nil, vault: nil,
                                                 lastObservationAt: nil, openedAt: nil))
                }
            }
            saveGuarded()
        }
        for i in guarded.indices {
            await refresh(guardedIndex: i)
        }
        recomputeAll()
    }

    private func refresh(guardedIndex i: Int) async {
        var g = guarded[i]
        do {
            let fetched = try await sync.fetchEstateEvents(estateID: g.estateID)
            // The owner first: their key is pinned from the ceremony that
            // made me a custodian, so their events are what everything else
            // hangs from.
            var directory = EstateLogVerifier.Directory(identities: [:])
            directory.identities[g.ownerHash] = try await ownerForHistory(g.ownerHash)
            let ownerOnly = EstateLogVerifier.admitted(fetched, ownerHash: g.ownerHash, custodianHashes: [], directory: directory)
            // The newest epoch statement names the custodians and their keys.
            if let epochEvent = ownerOnly.filter({ $0.kind == .epochPublished })
                .max(by: { ($0.occurredAtEpoch, $0.id) < ($1.occurredAtEpoch, $1.id) }),
               let body = epochEvent.body(EpochBody.self) {
                for (hash, key) in zip(body.custodianHashes, body.custodianPublicKeys) {
                    KeyPinStore.pin(hash: hash, publicKey: key)
                }
                g.epoch = body
                g.epochEventDigest = epochEvent.digest
                // Someone who is both a key holder and a recipient gets one
                // invite record (EstateNames.invite has no role in its name),
                // and the seal writes the recipient invite after the key
                // holder one, so the key holder role was lost and their phone
                // could never claim or tap (found 2026-10-17 on the web page).
                // The owner's signed statement names the key holders; trust it.
                if body.custodianHashes.contains(ownerHash) { g.roles.insert(.custodian) }
            }
            if let vaultEvent = ownerOnly.filter({ $0.kind == .vaultUpdated })
                .max(by: { ($0.occurredAtEpoch, $0.id) < ($1.occurredAtEpoch, $1.id) }),
               let body = vaultEvent.body(VaultBody.self) {
                g.vault = body
            }
            let custodianHashes = Set(g.epoch?.custodianHashes ?? [])
            for hash in custodianHashes {
                if let found = try? await lookup(hash) { directory.identities[hash] = found }
            }
            let admitted = EstateLogVerifier.admitted(fetched, ownerHash: g.ownerHash,
                                                      custodianHashes: custodianHashes, directory: directory)
            guardedEvents[g.estateID] = EstateLogVerifier.recheckedTaps(
                EstateLogStore.merged(guardedEvents[g.estateID] ?? [], admitted), directory: directory)
            noteSeen(admitted, at: clock.now)
            guarded[i] = g
            saveGuarded()
            saveLogs()
            await sync.ensureEstateSubscription(estateID: g.estateID)
            recomputeAll()
            await observeSilenceIfDue(guardedIndex: i)
        } catch {
            lastError = error.localizedDescription
            Self.log.error("refresh \(g.estateID.prefix(8), privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The owner, for checking the record. A deleted owner's record is no
    /// longer served by `fetchIdentity`, which used to freeze the record on
    /// every key holder's and recipient's phone the day the owner left, so
    /// the "I deleted my account" entry was never seen and a release could
    /// never be accepted. The history read is trusted only through the key
    /// this phone pinned when it met the owner.
    private func ownerForHistory(_ hash: String) async throws -> (RootIdentity, [DeviceEndorsement]) {
        do {
            return try await lookup(hash, forceRefresh: true)
        } catch {
            if let found = try? await sync.fetchIdentityForHistory(credentialIDHash: hash) {
                directoryCache[hash] = found
                return found
            }
            throw error
        }
    }

    /// A custodian's phone that sees the owner overdue says so, signed,
    /// once a day. Evidence, not a decision.
    private func observeSilenceIfDue(guardedIndex i: Int) async {
        let g = guarded[i]
        // Only a quiet rule has a silence worth observing. Break glass is
        // "overdue" from the day it is sealed, and saying so every day would
        // be noise signed into the record.
        guard g.isCustodian, let snapshot = guardedSnapshots[g.estateID], snapshot.policy.kind == .quiet,
              ReleaseMachine.state(snapshot, now: clock.now) == .overdue else { return }
        if let last = g.lastObservationAt, clock.now.timeIntervalSince(last) < 86_400 { return }
        do {
            let events = guardedEvents[g.estateID] ?? []
            let lastHB = events.filter { $0.kind == .heartbeat }.max { $0.occurredAtEpoch < $1.occurredAtEpoch }
            let body = try EstateEvent.encodeBody(ObservationBody(lastHeartbeatDigest: lastHB?.digest,
                                                                  lastHeartbeatAtEpoch: lastHB?.occurredAtEpoch))
            let event = try sign(.silenceObserved, estateID: g.estateID, payload: body, previous: EstateLogStore.headDigest(events))
            try await publish(event, into: g.estateID, mine: false)
            guarded[i].lastObservationAt = clock.now
            saveGuarded()
        } catch {
            Self.log.error("observe: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Custodian: the claim, the objection, the tap

    private func guardedEstate(_ estateID: String) throws -> (GuardedEstate, ReleaseSnapshot) {
        guard let g = guarded.first(where: { $0.estateID == estateID }), let s = guardedSnapshots[estateID] else {
            throw EngineError.noEstate
        }
        return (g, s)
    }

    func openClaim(estateID: String, reason: String) async throws {
        let (g, s) = try guardedEstate(estateID)
        try refuseIfCancelled(g)
        guard g.isCustodian, let epoch = g.epoch else { throw EngineError.notAllowed("You are not a custodian of this estate.") }
        guard ReleaseMachine.custodianCanClaim(s, now: clock.now) else {
            throw EngineError.notAllowed("A claim can only start once the owner has been silent for the full period.")
        }
        let events = guardedEvents[estateID] ?? []
        let lastHB = events.filter { $0.kind == .heartbeat }.max { $0.occurredAtEpoch < $1.occurredAtEpoch }
        let body = try EstateEvent.encodeBody(ClaimBody(claimID: UUID().uuidString, epoch: epoch.epoch,
                                                        lastHeartbeatAtEpoch: lastHB?.occurredAtEpoch, reason: reason))
        let event = try sign(.releaseClaimed, estateID: estateID, payload: body, previous: EstateLogStore.headDigest(events))
        try await publish(event, into: estateID, mine: false)
    }

    func object(estateID: String, note: String, withdraw: Bool = false) async throws {
        let (g, s) = try guardedEstate(estateID)
        guard g.isCustodian, let claim = s.claim else { throw EngineError.notAllowed("There is no claim to object to.") }
        let events = guardedEvents[estateID] ?? []
        let body = try EstateEvent.encodeBody(ObjectionBody(claimID: claim.id, withdrawn: withdraw, note: note))
        let event = try sign(withdraw ? .objectionWithdrawn : .objection, estateID: estateID, payload: body,
                             previous: EstateLogStore.headDigest(events))
        try await publish(event, into: estateID, mine: false)
    }

    /// Fetches this estate's epoch material and checks it against the
    /// owner's signed statement before trusting a byte of it.
    private func epochMaterial(for g: GuardedEstate) async throws -> EpochKeyMaterial {
        guard let epoch = g.epoch else { throw EngineError.noShare }
        guard let data = try await sync.fetchEstateBlob(name: EstateNames.epochBlob(g.estateID, epoch.epoch)) else {
            throw EngineError.notReady("The key material for this estate is not available yet.")
        }
        guard Data(SHA256.hash(data: data)) == epoch.materialDigest,
              let material = try? JSONDecoder().decode(EpochKeyMaterial.self, from: data),
              material.custodianShares.map(\.commitment) == epoch.shareCommitments,
              material.estateKeyCommitment == epoch.estateKeyCommitment else {
            throw EngineError.notReady("The key material does not match what the owner signed. Do not proceed.")
        }
        return material
    }

    /// My share, opened and checked. Stays in memory only.
    ///
    /// Opened only inside the tap: while a claim is open for keys and this
    /// key holder has not tapped yet (audit H1). At a rule of one the share
    /// IS the Estate Key, so a share opened at any other time would be the
    /// whole key in hand early. Not "after release": the tap needs the share
    /// BEFORE release, to pass it on to the claimant.
    ///
    /// This stops the shipped app. It cannot stop a rebuilt one, because the
    /// share is wrapped to this person's own phone. That is why the rule-of-
    /// one screens now say plainly what one key holder could do.
    private func myShare(estateID: String) async throws -> Shamir.Share {
        let (g, s) = try guardedEstate(estateID)
        guard ReleaseMachine.custodianCanAuthorize(s, now: clock.now, custodianHash: ownerHash) else {
            throw EngineError.notAllowed("Your key can only be used once a claim is open for keys.")
        }
        let mine = identity.kemPrivateBundles
        guard !mine.isEmpty else { throw EngineError.noDeviceKey }
        let material = try await epochMaterial(for: g)
        guard let share = try? EstateKeyHierarchy.openMyShare(material, custodianHash: ownerHash, mine: mine) else {
            throw EngineError.noShare
        }
        return share
    }

    /// The tap. Physical key on this phone, over a challenge bound to this
    /// exact claim and history, plus my share re-wrapped to the claimant.
    func authorize(estateID: String, ceremony: CeremonyManager) async throws {
        let (g, s) = try guardedEstate(estateID)
        try refuseIfCancelled(g)
        guard let myRoot = identity.rootIdentity else { throw EngineError.noDeviceKey }
        guard g.isCustodian, let epoch = g.epoch, let claim = s.claim else {
            throw EngineError.notAllowed("There is no open claim on this estate.")
        }
        guard ReleaseMachine.custodianCanAuthorize(s, now: clock.now, custodianHash: ownerHash) else {
            throw EngineError.notAllowed("The claim is not open for keys yet, or you have already used yours.")
        }
        let events = guardedEvents[estateID] ?? []
        let head = EstateLogStore.headDigest(events)
        let share = try await myShare(estateID: estateID)
        let claimantBundles = try await kemBundles(of: claim.claimantHash)
        let wrapped = try HybridWrap.wrapToAll(share.encoded, to: claimantBundles,
                                              aad: ReleaseChallenge.shareAAD(estateID: estateID, epoch: epoch.epoch, claimID: claim.id))
        let challenge = ReleaseChallenge.challenge(estateID: estateID, epoch: epoch.epoch, claimID: claim.id, recordHeadDigest: head)
        let assertion = try await ceremony.signReleaseAuthorization(challenge: challenge, myRoot: myRoot)
        let body = try EstateEvent.encodeBody(AuthorizationBody(claimID: claim.id, epoch: epoch.epoch,
                                                                recordHeadDigest: head, assertion: assertion,
                                                                shareForClaimant: wrapped))
        let event = try sign(.authorization, estateID: estateID, payload: body, previous: head)
        try await publish(event, into: estateID, mine: false)
    }

    // MARK: - Custodian: "I still have my key"

    /// The yearly tap (CustodyConfirmation.swift). Same ceremony as a
    /// release tap, different domain, no claim, no share. Allowed in any
    /// state: confirming custody during a claim is still just custody.
    func confirmCustody(estateID: String, ceremony: CeremonyManager) async throws {
        let (g, _) = try guardedEstate(estateID)
        guard let myRoot = identity.rootIdentity else { throw EngineError.noDeviceKey }
        guard g.isCustodian, let epoch = g.epoch else {
            throw EngineError.notAllowed("You do not hold a key for this estate.")
        }
        guard !DemoFixtures.isActive else { return }
        let events = guardedEvents[estateID] ?? []
        let head = EstateLogStore.headDigest(events)
        let challenge = CustodyConfirmation.challenge(estateID: estateID, epoch: epoch.epoch, recordHeadDigest: head)
        let assertion = try await ceremony.signReleaseAuthorization(challenge: challenge, myRoot: myRoot)
        let body = try EstateEvent.encodeBody(CustodyConfirmedBody(epoch: epoch.epoch, recordHeadDigest: head, assertion: assertion))
        let event = try sign(.custodyConfirmed, estateID: estateID, payload: body, previous: head)
        try await publish(event, into: estateID, mine: false)
    }

    /// When this phone's identity last confirmed custody of a key for
    /// `estateID`, by the record.
    func myLastCustodyConfirmation(estateID: String) -> Date? {
        CustodyConfirmation.latest(events: guardedEvents[estateID] ?? [])[ownerHash]
    }

    /// The moment this phone became a key holder for `estateID`, as the
    /// record tells it: the newest epoch statement's time, or the estate's
    /// creation. The clock a first confirmation is measured from.
    func custodySince(estateID: String) -> Date {
        let events = guardedEvents[estateID] ?? []
        if let g = guarded.first(where: { $0.estateID == estateID }), let digest = g.epochEventDigest,
           let epochEvent = events.first(where: { $0.digest == digest }) {
            return ReleaseFeed.effectiveTime(epochEvent)
        }
        return guardedSnapshots[estateID]?.estateCreatedAt ?? clock.now
    }

    /// True when this key holder's phone should be asking for the tap.
    func custodyConfirmationDue(estateID: String) -> Bool {
        guard let g = guarded.first(where: { $0.estateID == estateID }), g.isCustodian,
              let s = guardedSnapshots[estateID], s.releasedAt == nil else { return false }
        return CustodyConfirmation.isDue(lastConfirmed: myLastCustodyConfirmation(estateID: estateID),
                                         since: custodySince(estateID: estateID),
                                         months: s.policy.custodyConfirmMonths, now: clock.now)
    }

    // MARK: - Owner: each key holder's standing

    /// What the home screen says under each key holder. A confirmation
    /// counts only when its tap verifies under the key holder's PINNED
    /// root key, so "confirmed" means a key was physically tapped.
    func custodyStanding(for custodian: Custodian) -> CustodyConfirmation.Standing? {
        guard let e = estate, e.epochPublished else { return nil }
        let last = KeyPinStore.pinnedKey(for: custodian.rootHash).flatMap { key in
            CustodyConfirmation.latestVerified(events: ownerEvents, estateID: e.id,
                                               custodianHash: custodian.rootHash, rootPublicKey: key)
        }
        return CustodyConfirmation.standing(name: custodian.displayName, lastConfirmed: last,
                                            handedOverAt: custodian.addedAt,
                                            months: e.policy.custodyConfirmMonths, now: clock.now)
    }

    /// Which authorizations on the current claim carry a real tap: the
    /// assertion verifies under the custodian's pinned root key over the
    /// challenge it claims. The machine counted them by time; this is the
    /// cryptographic check before shares are combined.
    func verifiedAuthorizations(estateID: String) async throws -> [(event: EstateEvent, body: AuthorizationBody)] {
        let (g, s) = try guardedEstate(estateID)
        guard let claim = s.claim, let epoch = g.epoch else { return [] }
        // Spelled with its labels: an array of unlabelled tuples is a
        // different type and does not convert (see IdentityManager.authorityKeys).
        var out: [(event: EstateEvent, body: AuthorizationBody)] = []
        for event in (guardedEvents[estateID] ?? []) where event.kind == .authorization {
            guard let body = event.body(AuthorizationBody.self), body.claimID == claim.id, body.epoch == epoch.epoch,
                  let found = try? await lookup(event.actorHash),
                  ReleaseChallenge.tapVerifies(body, estateID: estateID, rootPublicKey: found.0.publicKey) else { continue }
            out.append((event: event, body: body))
        }
        return out
    }

    /// The claimant combines. M verified taps, M shares opened on this
    /// phone, each checked against its commitment, the Estate Key recovered
    /// and checked against ITS commitment, then published in the clear in a
    /// signed `released` event.
    func release(estateID: String) async throws {
        let (g, s) = try guardedEstate(estateID)
        try refuseIfCancelled(g)
        let mine = identity.kemPrivateBundles
        guard !mine.isEmpty else { throw EngineError.noDeviceKey }
        guard let claim = s.claim, claim.claimantHash == ownerHash else {
            throw EngineError.notAllowed("Only the custodian who opened the claim can combine the keys.")
        }
        guard ReleaseMachine.claimantCanRelease(s, now: clock.now), let epoch = g.epoch else {
            throw EngineError.notAllowed("Not enough custodians have tapped yet.")
        }
        let material = try await epochMaterial(for: g)
        var shares: [Shamir.Share] = []
        let aad = ReleaseChallenge.shareAAD(estateID: estateID, epoch: epoch.epoch, claimID: claim.id)
        for (_, body) in try await verifiedAuthorizations(estateID: estateID) {
            if let encoded = mine.lazy.compactMap({ try? HybridWrap.openAny(body.shareForClaimant, with: $0, aad: aad) }).first,
               let share = Shamir.Share(encoded: encoded) {
                shares.append(share)
            }
        }
        if let own = try? EstateKeyHierarchy.openMyShare(material, custodianHash: ownerHash, mine: mine),
           !shares.contains(where: { $0.index == own.index }) {
            shares.append(own)
        }
        // A share that does not match the owner's commitment for its slot is
        // dropped, not fatal: one key holder sending a bad share must not stop
        // everyone else's release. Too few good shares still fails, with counts.
        let checked = shares.filter { share in
            material.custodianShares.contains { $0.shareIndex == share.index && $0.commitment == share.commitment }
        }
        if checked.count < shares.count {
            Self.log.error("release: dropped \(shares.count - checked.count, privacy: .public) share(s) that did not match their commitment")
        }
        let estateKey = try EstateKeyHierarchy.recoverEstateKey(material, submitted: checked)
        let body = try EstateEvent.encodeBody(ReleasedBody(claimID: claim.id, epoch: epoch.epoch,
                                                           shareIndexes: Array(Set(checked.map(\.index))).sorted(),
                                                           estateKey: estateKey))
        let event = try sign(.released, estateID: estateID, payload: body,
                             previous: EstateLogStore.headDigest(guardedEvents[estateID] ?? []))
        try await publish(event, into: estateID, mine: false)
    }

    // MARK: - Recipient: opening

    struct OpenedEnvelope: Identifiable, Hashable {
        var id: String { entry.envelopeID }
        let entry: KeyTableEntry
        let payload: Envelope.Payload
    }

    /// After release: the published Estate Key plus my own KEM key open my
    /// table, and only mine. Media is fetched on demand by `openMedia`.
    ///
    /// A RIGHT AWAY RULE (PRODUCT.md section 17) opens with no release: the
    /// owner's own signed rule says so, and the table's Table Key is wrapped
    /// straight to my devices. Both must hold. A direct table in a quiet
    /// rule is never opened, so a quiet rule cannot open early even if a
    /// table were made wrongly.
    func openEnvelopes(estateID: String) async throws -> [OpenedEnvelope] {
        let (g, s) = try guardedEstate(estateID)
        let bundles = identity.kemPrivateBundles
        guard !bundles.isEmpty else { throw EngineError.noDeviceKey }
        let rightAway = s.policy.kind == .rightAway
        let log = guardedEvents[estateID] ?? []
        var releasedKey: Data?
        if !rightAway {
            // Exactly the release the feed judged (audit C1 and N2), never
            // simply the newest `released` event in the log.
            guard let releasedAt = s.releasedAt, releasedAt <= clock.now,
                  let releaseID = s.releaseEventID,
                  let released = log.first(where: { $0.id == releaseID && $0.kind == .released })?.body(ReleasedBody.self)
            else { throw EngineError.notReleased }
            // Check the key against the owner's own signed commitment before a
            // single table is tried. The feed already did; this is the last line,
            // and it fails loudly rather than skipping tables in silence.
            let keyHash = Data(SHA256.hash(data: released.estateKey))
            guard log.contains(where: { event in
                guard event.kind == .epochPublished, event.actorHash == g.ownerHash,
                      let statement = event.body(EpochBody.self) else { return false }
                return statement.epoch == released.epoch && statement.estateKeyCommitment == keyHash
            }) else {
                throw EngineError.notReady("The published key does not match what the owner sealed. Nothing was opened.")
            }
            releasedKey = released.estateKey
        }
        var out: [OpenedEnvelope] = []
        for tableID in g.vault?.tableIDs ?? [] {
            guard let data = try await sync.fetchEstateBlob(name: EstateNames.tableBlob(estateID, tableID)),
                  let wrap = try? JSONDecoder().decode(RecipientTableWrap.self, from: data) else { continue }
            // Try this phone's bundle, then the sponsored virtual device's.
            // A table that opens with neither is not mine, by design.
            let found: Data?
            if rightAway {
                found = wrap.opensRightAway
                    ? bundles.lazy.compactMap({ try? EstateKeyHierarchy.openTableKeyDirect(wrap, estateID: estateID, mine: $0) }).first
                    : nil
            } else if let releasedKey, !wrap.opensRightAway {
                found = bundles.lazy.compactMap({ mine in
                    try? EstateKeyHierarchy.openTableKeyAsRecipient(wrap, estateID: estateID,
                                                                    estateKey: releasedKey, mine: mine)
                }).first
            } else {
                found = nil
            }
            guard let tableKey = found else { continue }
            let table = try EstateKeyHierarchy.openTable(wrap, estateID: estateID, tableKey: tableKey)
            for entry in table.entries.sorted(by: { $0.revealOrder < $1.revealOrder }) {
                guard let payloadID = entry.blobIDs.first,
                      let blob = try await sync.fetchEstateBlob(name: EstateNames.contentBlob(estateID, payloadID)) else { continue }
                let plaintext = try EstateKeyHierarchy.openContent(blob, contentKey: entry.contentKey, estateID: estateID, blobID: payloadID)
                let payload = try JSONDecoder().decode(Envelope.Payload.self, from: plaintext)
                out.append(OpenedEnvelope(entry: entry, payload: payload))
            }
        }
        if let i = guarded.firstIndex(where: { $0.estateID == estateID }), guarded[i].openedAt == nil {
            guarded[i].openedAt = clock.now
            saveGuarded()
        }
        return out
    }

    func openMedia(_ item: MediaItem, entry: KeyTableEntry, estateID: String) async throws -> Data {
        guard let blob = try await sync.fetchEstateBlob(name: EstateNames.contentBlob(estateID, item.blobID)) else {
            throw EngineError.notReady("That file is not available.")
        }
        let plaintext = try EstateKeyHierarchy.openContent(blob, contentKey: entry.contentKey, estateID: estateID, blobID: item.blobID)
        guard Data(SHA256.hash(data: plaintext)) == item.sha256 else {
            throw EngineError.notReady("That file does not match what the owner sealed.")
        }
        return plaintext
    }

    // MARK: - Wipe

    static func wipe(ownerHash: String) {
        // Every rule the book lists, plus every id a rule could ever have
        // had (RuleBook.allStoreHashes), so nothing is left behind.
        for storeHash in RuleBook.allStoreHashes(ownerHash: ownerHash) {
            EstateStore.wipe(ownerHash: storeHash)
            EstateMediaStore.wipe(ownerHash: storeHash)
        }
    }

    /// The rule's name changed (EstateEngines.rename). Metadata only: it
    /// is in no signature and no share. The next seal carries it in the
    /// invite so key holders see the new name.
    func rename(slot newSlot: RuleSlot) {
        guard newSlot.id == slot.id else { return }
        slot = newSlot
    }
}
