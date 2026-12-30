// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CryptoKit

//  EstateKeyTests.swift
//  Seal
//
//  The hierarchy in Estate/EstateKeys.swift, end to end, with real hybrid
//  wraps. These are the tests that say "the owner always reads, M custodians
//  can release, M-1 cannot, a bad share is named, a recipient sees only their
//  own table, and rotation leaves the blobs alone."

enum EstateKeyTests {

    static var suites: [SelfTest.Suite] { [
        .init(name: "estatekeys.hybridWrap") { try hybridWrap($0) },
        .init(name: "estatekeys.epoch") { try epoch($0) },
        .init(name: "estatekeys.tables") { try tables($0) },
        .init(name: "estatekeys.rotation") { try rotation($0) },
        .init(name: "estatekeys.stoppedReseal") { try stoppedReseal($0) },
        .init(name: "estatekeys.newDevice") { try newDevice($0) },
        .init(name: "estatekeys.shareForAKeySetUpForThem") { try shareForAKeySetUpForThem($0) },
        .init(name: "estatekeys.rightAway") { try rightAway($0) },
    ] }

    /// PRODUCT.md section 17: a right away table opens for its recipient
    /// with their own key and nothing else; a release table still needs the
    /// Estate Key; nobody else opens either; a quiet table's bytes do not
    /// change; a new device is covered without touching the table.
    static func rightAway(_ t: SelfTest.Context) throws {
        let estateID = UUID().uuidString
        let owner = hybridDevice()
        let brother = hybridDevice()
        let stranger = hybridDevice()
        let newPhone = legacyDevice()
        let table = KeyTable(recipientHash: "brother", entries: [
            KeyTableEntry(envelopeID: "e1", contentKey: EstateCrypto.randomKey(), title: "The house", revealOrder: 0, blobIDs: ["b1"])
        ])
        let tableKey = EstateCrypto.randomKey()
        let tableID = UUID().uuidString
        let bottle = try EstateKeyHierarchy.wrapTableDirect(table, tableID: tableID, tableKey: tableKey, estateID: estateID,
                                                            ownerBundles: [owner.publicBundle.encoded],
                                                            recipientBundles: [brother.publicBundle.encoded])
        t.check(bottle.opensRightAway, "a right away table says so")
        t.check(bottle.releaseWraps.isEmpty && bottle.epoch == 0, "a right away table has no release wraps and no epoch")
        let opened = try EstateKeyHierarchy.openTableKeyDirect(bottle, estateID: estateID, mine: brother)
        t.equal(try EstateKeyHierarchy.openTable(bottle, estateID: estateID, tableKey: opened), table, "the recipient opens it with their own key, no release")
        let ownerKey = try EstateKeyHierarchy.openTableKeyAsOwner(bottle, estateID: estateID, mine: owner)
        t.equal(ownerKey, tableKey, "the owner still opens it")
        t.throwsError("a stranger cannot open a right away table") {
            _ = try EstateKeyHierarchy.openTableKeyDirect(bottle, estateID: estateID, mine: stranger)
        }
        t.throwsError("a right away table is bound to its estate") {
            _ = try EstateKeyHierarchy.openTableKeyDirect(bottle, estateID: UUID().uuidString, mine: brother)
        }
        // The same table moved under another id does not open.
        let moved = RecipientTableWrap(tableID: UUID().uuidString, ownerWraps: bottle.ownerWraps, releaseWraps: [],
                                       epoch: 0, ciphertext: bottle.ciphertext, directWraps: bottle.directWraps)
        t.throwsError("a right away wrap is bound to its table id") {
            _ = try EstateKeyHierarchy.openTableKeyDirect(moved, estateID: estateID, mine: brother)
        }
        // A quiet table never opens the direct way, and encodes exactly as before.
        let quiet = try EstateKeyHierarchy.wrapTable(table, tableID: tableID, tableKey: tableKey, estateID: estateID,
                                                     epoch: 1, estateKey: EstateCrypto.randomKey(),
                                                     ownerBundles: [owner.publicBundle.encoded],
                                                     recipientBundles: [brother.publicBundle.encoded])
        t.check(!quiet.opensRightAway, "a quiet table is not right away")
        t.throwsError("a quiet table never opens without the release") {
            _ = try EstateKeyHierarchy.openTableKeyDirect(quiet, estateID: estateID, mine: brother)
        }
        let quietJSON = String(decoding: try JSONEncoder().encode(quiet), as: UTF8.self)
        t.check(!quietJSON.contains("directWraps"), "a quiet table's published bytes have no directWraps key")
        t.throwsError("a right away table never opens as a release table") {
            _ = try EstateKeyHierarchy.openTableKeyAsRecipient(bottle, estateID: estateID, estateKey: EstateCrypto.randomKey(), mine: brother)
        }
        // A new phone: only the direct wraps change.
        let covered = try EstateKeyHierarchy.rewrapDirect(bottle, tableKey: tableKey, estateID: estateID,
                                                          recipientBundles: [brother.publicBundle.encoded, newPhone.publicBundle.encoded])
        t.equal(covered.ciphertext, bottle.ciphertext, "a new device leaves the table ciphertext alone")
        t.equal(try EstateKeyHierarchy.openTableKeyDirect(covered, estateID: estateID, mine: newPhone), tableKey, "the new device opens it")
        // Round trip through JSON, the way it is published.
        let decoded = try JSONDecoder().decode(RecipientTableWrap.self, from: try JSONEncoder().encode(bottle))
        t.equal(try EstateKeyHierarchy.openTableKeyDirect(decoded, estateID: estateID, mine: brother), tableKey, "a published right away table round trips")
    }

    /// A device with both KEM halves, like a phone that signed in after the
    /// hybrid bundle landed.
    static func hybridDevice() -> KEMPrivateBundle {
        KEMPrivateBundle(x25519: Curve25519.KeyAgreement.PrivateKey(),
                         mlkem768Seed: KEMPrivateBundle.newMLKEMSeed())
    }

    /// A device with only X25519, like a phone that has not signed in since.
    static func legacyDevice() -> KEMPrivateBundle {
        KEMPrivateBundle(x25519: Curve25519.KeyAgreement.PrivateKey(), mlkem768Seed: nil)
    }

    static func hybridWrap(_ t: SelfTest.Context) throws {
        let secret = EstateCrypto.randomKey()
        let aad = Data("test".utf8)
        let hybrid = hybridDevice()
        let legacy = legacyDevice()

        let bundle = hybrid.publicBundle
        t.equal(bundle.isHybrid, hybrid.mlkem768Seed != nil, "a device with a lattice seed publishes a hybrid bundle")
        guard bundle.isHybrid else {
            t.check(true, "below iOS 26: classical only, hybrid checks skipped")
            return
        }
        t.equal(KEMBundle.parse(bundle.encoded), bundle, "hybrid bundle round-trips through its encoding")
        t.equal(KEMBundle.parse(legacy.publicBundle.encoded), legacy.publicBundle, "legacy bundle round-trips")
        t.check(KEMBundle.parse(Data(repeating: 1, count: 33)) == nil, "an odd length is not a bundle")

        let env = try HybridWrap.wrap(secret, to: bundle, aad: aad)
        t.equal(env.suite, HybridWrap.hybridSuite, "hybrid suite recorded")
        t.equal(env.mlkemCiphertext?.count, KEMBundle.mlkem768CiphertextLength, "ML-KEM-768 ciphertext length")
        t.equal(try HybridWrap.open(env, with: hybrid, aad: aad), secret, "hybrid wrap opens")
        t.throwsError("wrong AAD is refused") { _ = try HybridWrap.open(env, with: hybrid, aad: Data("other".utf8)) }
        t.throwsError("another device cannot open it") { _ = try HybridWrap.open(env, with: hybridDevice(), aad: aad) }

        let classical = try HybridWrap.wrap(secret, to: legacy.publicBundle, aad: aad)
        t.equal(classical.suite, HybridWrap.classicalSuite, "legacy recipient gets the classical suite, and it says so")
        t.equal(try HybridWrap.open(classical, with: legacy, aad: aad), secret, "classical wrap opens")

        let all = try HybridWrap.wrapToAll(secret, to: [bundle.encoded, legacy.publicBundle.encoded, Data()], aad: aad)
        t.equal(all.count, 2, "wrapToAll skips empty keys and wraps the rest")
        t.equal(try HybridWrap.openAny(all, with: legacy, aad: aad), secret, "openAny finds our copy")
    }

    static func epoch(_ t: SelfTest.Context) throws {
        let estateID = UUID().uuidString
        let estateKey = EstateCrypto.randomKey()
        let ownerPhone = hybridDevice()
        let custodianDevices = (0..<3).map { _ in hybridDevice() }
        let custodians = custodianDevices.enumerated().map {
            EstateKeyHierarchy.Custodian(hash: "custodian\($0.offset)", kemBundles: [$0.element.publicBundle.encoded])
        }
        let material = try EstateKeyHierarchy.makeEpoch(estateID: estateID, epoch: 1, estateKey: estateKey,
                                                        ownerBundles: [ownerPhone.publicBundle.encoded],
                                                        custodians: custodians, threshold: 2)
        t.equal(material.custodianCount, 3, "three custodian slots")
        t.equal(try EstateKeyHierarchy.openEstateKeyAsOwner(material, mine: ownerPhone), estateKey, "the owner always reads")
        t.throwsError("a custodian cannot open the owner wrap") {
            _ = try EstateKeyHierarchy.openEstateKeyAsOwner(material, mine: custodianDevices[0])
        }

        var shares: [Shamir.Share] = []
        for (i, device) in custodianDevices.enumerated() {
            shares.append(try EstateKeyHierarchy.openMyShare(material, custodianHash: "custodian\(i)", mine: device))
        }
        t.throwsError("a custodian cannot open somebody else's share") {
            _ = try EstateKeyHierarchy.openMyShare(material, custodianHash: "custodian1", mine: custodianDevices[0])
        }
        t.equal(try EstateKeyHierarchy.recoverEstateKey(material, submitted: [shares[0], shares[2]]), estateKey,
                "two of three custodians recover the Estate Key")
        t.throwsError("one of three cannot") {
            _ = try EstateKeyHierarchy.recoverEstateKey(material, submitted: [shares[1]])
        }
        // A bad share is NAMED, not silently combined.
        var corrupt = shares[1].bytes; corrupt[0] ^= 0xFF
        let bad = Shamir.Share(index: shares[1].index, bytes: corrupt)
        do {
            _ = try EstateKeyHierarchy.recoverEstateKey(material, submitted: [shares[0], bad])
            t.fail("a corrupt share was accepted")
        } catch EstateKeyError.badShare(let who) {
            t.equal(who, "custodian1", "the corrupt share is attributed to its custodian")
        } catch {
            t.fail("wrong error for a corrupt share", "\(error)")
        }
        t.throwsError("threshold above custodian count is refused") {
            _ = try EstateKeyHierarchy.makeEpoch(estateID: estateID, epoch: 1, estateKey: estateKey,
                                                 ownerBundles: [ownerPhone.publicBundle.encoded],
                                                 custodians: custodians, threshold: 4)
        }
    }

    static func tables(_ t: SelfTest.Context) throws {
        let estateID = UUID().uuidString
        let estateKey = EstateCrypto.randomKey()
        let owner = hybridDevice()
        let wife = hybridDevice()
        let partner = legacyDevice()
        let contentKey = EstateCrypto.randomKey()
        let table = KeyTable(recipientHash: "wife", entries: [
            KeyTableEntry(envelopeID: "e1", contentKey: contentKey, title: "Every password", revealOrder: 1, blobIDs: ["b1"])
        ])
        let tableKey = EstateCrypto.randomKey()
        // A random table id, which is what EstateEngine publishes
        // (Estate.TableKeyRecord seeds it with a UUID). The fixture used to
        // say "t-wife", which named the recipient in the clear and failed the
        // isolation check below, correctly.
        let tableID = UUID().uuidString
        let wrap = try EstateKeyHierarchy.wrapTable(table, tableID: tableID, tableKey: tableKey, estateID: estateID,
                                                    epoch: 1, estateKey: estateKey,
                                                    ownerBundles: [owner.publicBundle.encoded],
                                                    recipientBundles: [wife.publicBundle.encoded])
        // Owner path.
        let ownerKey = try EstateKeyHierarchy.openTableKeyAsOwner(wrap, estateID: estateID, mine: owner)
        t.equal(try EstateKeyHierarchy.openTable(wrap, estateID: estateID, tableKey: ownerKey), table, "owner opens the table")
        // Recipient before release: has the outer key, not the Estate Key.
        t.throwsError("recipient cannot open before release") {
            _ = try EstateKeyHierarchy.openTableKeyAsRecipient(wrap, estateID: estateID, estateKey: EstateCrypto.randomKey(), mine: wife)
        }
        // Recipient after release.
        let released = try EstateKeyHierarchy.openTableKeyAsRecipient(wrap, estateID: estateID, estateKey: estateKey, mine: wife)
        t.equal(try EstateKeyHierarchy.openTable(wrap, estateID: estateID, tableKey: released), table, "recipient opens after release")
        // Somebody else holding the released Estate Key: isolation.
        do {
            _ = try EstateKeyHierarchy.openTableKeyAsRecipient(wrap, estateID: estateID, estateKey: estateKey, mine: partner)
            t.fail("another person opened a table not addressed to them")
        } catch EstateKeyError.tableNotForMe {
            t.check(true, "a table not addressed to me is tableNotForMe")
        } catch {
            t.fail("wrong error for isolation", "\(error)")
        }
        // Nothing in the wrap names the recipient: not their hash, not the
        // table's own id, not anything else outside the ciphertext.
        let encoded = try JSONEncoder().encode(wrap)
        let published = String(decoding: encoded, as: UTF8.self)
        t.check(!published.contains(table.recipientHash), "the published table wrap never names its recipient")
        t.check(!wrap.tableID.contains(table.recipientHash), "the table id is not derived from the recipient")
        // Content.
        let letter = Data("Dear you".utf8)
        let sealed = try EstateKeyHierarchy.sealContent(letter, contentKey: contentKey, estateID: estateID, blobID: "b1")
        t.equal(try EstateKeyHierarchy.openContent(sealed, contentKey: contentKey, estateID: estateID, blobID: "b1"), letter, "content round trips")
        t.throwsError("content bound to its blob id") {
            _ = try EstateKeyHierarchy.openContent(sealed, contentKey: contentKey, estateID: estateID, blobID: "b2")
        }
    }

    static func rotation(_ t: SelfTest.Context) throws {
        let estateID = UUID().uuidString
        let owner = hybridDevice()
        let wife = hybridDevice()
        let key1 = EstateCrypto.randomKey()
        let key2 = EstateCrypto.randomKey()
        let tableKey = EstateCrypto.randomKey()
        let table = KeyTable(recipientHash: "wife", entries: [])
        let wrap1 = try EstateKeyHierarchy.wrapTable(table, tableID: "t", tableKey: tableKey, estateID: estateID,
                                                     epoch: 1, estateKey: key1,
                                                     ownerBundles: [owner.publicBundle.encoded],
                                                     recipientBundles: [wife.publicBundle.encoded])
        let wrap2 = try EstateKeyHierarchy.rewrap(wrap1, tableKey: tableKey, estateID: estateID, newEpoch: 2,
                                                  newEstateKey: key2, recipientBundles: [wife.publicBundle.encoded])
        t.equal(wrap2.ciphertext, wrap1.ciphertext, "rotation never touches the table ciphertext")
        t.equal(wrap2.ownerWraps, wrap1.ownerWraps, "rotation never touches the owner wraps")
        t.equal(wrap2.epoch, 2, "new epoch recorded")
        t.throwsError("the old Estate Key no longer opens the rotated table") {
            _ = try EstateKeyHierarchy.openTableKeyAsRecipient(wrap2, estateID: estateID, estateKey: key1, mine: wife)
        }
        t.equal(try EstateKeyHierarchy.openTableKeyAsRecipient(wrap2, estateID: estateID, estateKey: key2, mine: wife),
                tableKey, "the new Estate Key opens it")
    }

    /// The writer set the key up, so the share is wrapped to the key's
    /// virtual device. Its holder first signs in on a phone years later.
    static func shareForAKeySetUpForThem(_ t: SelfTest.Context) throws {
        let phone = hybridDevice(), virtual = hybridDevice(), owner = hybridDevice()
        let material = try EstateKeyHierarchy.makeEpoch(estateID: "E", epoch: 1, estateKey: EstateCrypto.randomKey(),
                                                        ownerBundles: [owner.publicBundle.encoded],
                                                        custodians: [.init(hash: "mom", kemBundles: [virtual.publicBundle.encoded])],
                                                        threshold: 1)
        t.throwsError("the phone's own key alone cannot open it") {
            _ = try EstateKeyHierarchy.openMyShare(material, custodianHash: "mom", mine: [phone])
        }
        let share = try EstateKeyHierarchy.openMyShare(material, custodianHash: "mom", mine: [phone, virtual])
        t.equal(share.commitment, material.custodianShares[0].commitment, "the secret behind the key opens it")
    }

    /// A re-seal under a new Estate Key, cut off after every step in turn
    /// (KeySwitch.swift). Whichever key is live then opens the letter.
    static func stoppedReseal(_ t: SelfTest.Context) throws {
        let estateID = UUID().uuidString
        let owner = hybridDevice(), reader = hybridDevice(), holder = hybridDevice()
        let table = KeyTable(recipientHash: "reader", entries: [
            KeyTableEntry(envelopeID: "e1", contentKey: EstateCrypto.randomKey(), title: "Letter", revealOrder: 0, blobIDs: ["b1"])
        ])
        func seal(_ epoch: UInt64, _ key: Data, _ id: String, keep: [String]) throws -> [KeySwitch.Step] {
            let material = try EstateKeyHierarchy.makeEpoch(estateID: estateID, epoch: epoch, estateKey: key,
                                                            ownerBundles: [owner.publicBundle.encoded],
                                                            custodians: [.init(hash: "holder", kemBundles: [holder.publicBundle.encoded])],
                                                            threshold: 1)
            let wrap = try EstateKeyHierarchy.wrapTable(table, tableID: id, tableKey: EstateCrypto.randomKey(), estateID: estateID,
                                                        epoch: epoch, estateKey: key, ownerBundles: [owner.publicBundle.encoded],
                                                        recipientBundles: [reader.publicBundle.encoded])
            let data = try EstateEvent.encodeBody(material)
            let body = EpochBody(epoch: epoch, threshold: 1, custodianHashes: ["holder"], custodianPublicKeys: [Data()],
                                 shareCommitments: material.custodianShares.map(\.commitment),
                                 estateKeyCommitment: material.estateKeyCommitment, materialDigest: Data(SHA256.hash(data: data)))
            return try KeySwitch.steps(estateID: estateID, material: data, body: body, tables: [wrap], keep: keep)
        }
        let keys: [UInt64: Data] = [1: EstateCrypto.randomKey(), 2: EstateCrypto.randomKey()]
        let first = try seal(1, keys[1]!, "old", keep: [])
        let second = try seal(2, keys[2]!, "new", keep: ["old"])
        for done in 0...second.count {
            var stored: [String: Data] = [:], listed: [String] = [], live: UInt64 = 0
            for step in first + second.prefix(done) {
                switch step {
                case .save(let data, let name): stored[name] = data
                case .list(let ids): listed = ids
                case .goLive(let body): live = body.epoch
                }
            }
            let opened = listed.compactMap { id -> KeyTable? in
                guard let data = stored[EstateNames.tableBlob(estateID, id)],
                      let wrap = try? JSONDecoder().decode(RecipientTableWrap.self, from: data),
                      let key = try? EstateKeyHierarchy.openTableKeyAsRecipient(wrap, estateID: estateID, estateKey: keys[live]!, mine: reader)
                else { return nil }
                return try? EstateKeyHierarchy.openTable(wrap, estateID: estateID, tableKey: key)
            }
            t.equal(opened, [table], "stopped after step \(done): the letter opens, once")
            t.equal(live, done == second.count ? 2 : 1, "stopped after step \(done): the new key goes live last")
        }
    }

    /// A recipient endorses a second device after the owner sealed
    /// (EstateEngine.coverNewRecipientDevices). The owner's phone redoes the
    /// release wraps at the SAME epoch under the SAME Estate Key, to both
    /// devices. The new device opens, the old one still does, and nothing
    /// else in the published table moves.
    static func newDevice(_ t: SelfTest.Context) throws {
        let estateID = UUID().uuidString
        let owner = hybridDevice()
        let oldPhone = hybridDevice()
        let newPhone = hybridDevice()
        let stranger = hybridDevice()
        let estateKey = EstateCrypto.randomKey()
        let tableKey = EstateCrypto.randomKey()
        let table = KeyTable(recipientHash: "riley", entries: [
            KeyTableEntry(envelopeID: "e1", contentKey: EstateCrypto.randomKey(), title: "For Riley", revealOrder: 1, blobIDs: ["b1"])
        ])
        let sealed = try EstateKeyHierarchy.wrapTable(table, tableID: UUID().uuidString, tableKey: tableKey,
                                                      estateID: estateID, epoch: 3, estateKey: estateKey,
                                                      ownerBundles: [owner.publicBundle.encoded],
                                                      recipientBundles: [oldPhone.publicBundle.encoded])
        t.throwsError("before the rewrap, the new device opens nothing") {
            _ = try EstateKeyHierarchy.openTableKeyAsRecipient(sealed, estateID: estateID, estateKey: estateKey, mine: newPhone)
        }

        // What the owner's phone does: the Table Key through its own wrap,
        // then the release wraps again, same epoch, same Estate Key.
        let ownerTableKey = try EstateKeyHierarchy.openTableKeyAsOwner(sealed, estateID: estateID, mine: owner)
        t.equal(ownerTableKey, tableKey, "the owner opens the Table Key it rewraps")
        let covered = try EstateKeyHierarchy.rewrap(sealed, tableKey: ownerTableKey, estateID: estateID,
                                                    newEpoch: sealed.epoch, newEstateKey: estateKey,
                                                    recipientBundles: [oldPhone.publicBundle.encoded,
                                                                       newPhone.publicBundle.encoded])
        t.equal(covered.ciphertext, sealed.ciphertext, "the table ciphertext is unchanged")
        t.equal(covered.ownerWraps, sealed.ownerWraps, "the owner wraps are unchanged")
        t.equal(covered.tableID, sealed.tableID, "the table id is unchanged")
        t.equal(covered.epoch, sealed.epoch, "the epoch is unchanged")
        t.equal(covered.releaseWraps.count, 2, "one release wrap per device")

        let viaNew = try EstateKeyHierarchy.openTableKeyAsRecipient(covered, estateID: estateID, estateKey: estateKey, mine: newPhone)
        t.equal(viaNew, tableKey, "the new device opens the table after release")
        t.equal(try EstateKeyHierarchy.openTable(covered, estateID: estateID, tableKey: viaNew), table,
                "and reads the same table")
        t.equal(try EstateKeyHierarchy.openTableKeyAsRecipient(covered, estateID: estateID, estateKey: estateKey, mine: oldPhone),
                tableKey, "the old device still opens it")
        t.throwsError("nobody else does") {
            _ = try EstateKeyHierarchy.openTableKeyAsRecipient(covered, estateID: estateID, estateKey: estateKey, mine: stranger)
        }
        t.throwsError("and the new device still needs the released Estate Key") {
            _ = try EstateKeyHierarchy.openTableKeyAsRecipient(covered, estateID: estateID,
                                                              estateKey: EstateCrypto.randomKey(), mine: newPhone)
        }

        // Which recipients the engine would rewrap.
        let a = Estate.deviceDigests([oldPhone.publicBundle.encoded])
        let ab = Estate.deviceDigests([newPhone.publicBundle.encoded, oldPhone.publicBundle.encoded])
        t.equal(ab, Estate.deviceDigests([oldPhone.publicBundle.encoded, newPhone.publicBundle.encoded]),
                "device digests do not depend on the order the directory returned them")
        t.equal(Estate.recipientsNeedingWraps(published: ["riley": a], current: ["riley": a]), [],
                "nothing to do when the devices match")
        t.equal(Estate.recipientsNeedingWraps(published: ["riley": a], current: ["riley": ab]), ["riley"],
                "a newly endorsed device makes the recipient due")
        t.equal(Estate.recipientsNeedingWraps(published: [:], current: ["riley": a]), ["riley"],
                "an estate sealed before the record existed is repaired once")
        t.equal(Estate.recipientsNeedingWraps(published: ["riley": a], current: [:]), [],
                "a recipient the directory could not vouch for is never rewrapped to nobody")
    }
}
