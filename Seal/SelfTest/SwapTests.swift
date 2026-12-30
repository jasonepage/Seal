// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

//  SwapTests.swift
//  Seal
//
//  The Swap (PRODUCT.md section 20): the page's vector opens here, nothing
//  opens before both are sealed, and the screens' states follow.
//  The relay's own rules are tested in tools/webtests/swap.test.mjs.

enum SwapTests {
    static var suites: [SelfTest.Suite] { [
        .init(name: "swap.vector") { try vector($0) },
        .init(name: "swap.bothOrNeither") { try bothOrNeither($0) },
        .init(name: "swap.files") { try files($0) },
        .init(name: "swap.noRevealSkipped") { noRevealSkipped($0) },
        .init(name: "swap.links") { links($0) },
        .init(name: "swap.questions") { questions($0) },
    ] }

    /// Made by site/swap/js/proto.js (tools/webtests/swap-vector.json).
    static func vector(_ t: SelfTest.Context) throws {
        let secret = SwapCrypto.secret(from: URL(string: "https://sealmessenger.com/swap/#AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA")!)!
        t.equal(SwapCrypto.name(secret, 3, .second), "4feb5a2d2104cfee888e07f3bdba9442", "record name")
        t.equal(SwapCrypto.inbox(secret, role: "a"), "0434250a7f649ef52b615e9538d0c5fd", "inbox")
        let side = SwapSide(note: Data(base64Encoded: "80jHi2SL5Qtfv4/Ywl7rXVyMJoyT9M3ToJdsftFC03ebAOzM881cfAmXTLJnA7XkWKTF9JZ/QQoMhqEt1KgLg1cqgw==")!,
                            answer: Data(base64Encoded: "VzORVtlRT5wzduUDlczKRcmPzL95zPJDrGhTkDfgJsnTUlckHuN2XogVVPYvo0Qic2B7i1o=")!,
                            half: Data(base64Encoded: "7t3SL6vKNSpS3rvqbLKwPdvQwQgUs/xRFOyU/iqFPP0=")!)
        let opened = try SwapCrypto.open(side, secret, round: 3, slot: .second)
        t.equal(opened.answer?.text, "Café, and you were late.", "the page's answer opens here")
        t.equal(opened.note.from, "Maya", "and so does its note")
        t.throwsError("not in another round") { _ = try SwapCrypto.open(side, secret, round: 2, slot: .second) }
    }

    static func bothOrNeither(_ t: SelfTest.Context) throws {
        let secret = SwapCrypto.newSecret()
        let a = try SwapCrypto.seal(secret, round: 1, slot: .first,
                                    note: SwapNote(from: "Jason", to: "Mike", role: "a", question: "Q?"), answer: .init(text: "A"))
        let b = try SwapCrypto.seal(secret, round: 1, slot: .second,
                                    note: SwapNote(from: "Mike", to: "Jason", role: "b"), answer: .init(text: "B"))
        func side(_ r: SwapSealRequest, _ open: Bool) -> SwapSide { .init(note: r.note, answer: r.answer, half: open ? r.half : nil) }
        t.equal(a.other, b.name, "each answer waits for the other one")
        t.equal(b.inbox, SwapCrypto.inbox(secret, role: "a"), "Mike's answer wakes Jason's phone")

        var mike = SwapPair(secret: secret, role: "b", name: "")
        SwapStore.apply(.init(first: side(a, false), second: nil), number: 1, to: &mike)
        t.equal(mike.status, .answer, "Mike has an envelope waiting")
        t.equal(mike.name, "Jason", "with Jason's name on it")
        t.equal(mike.rounds[0].question, "Q?", "and the question")
        t.check(mike.rounds[0].theirs == nil, "and cannot read the answer")

        var jason = SwapPair(secret: secret, role: "a", name: "Mike")
        SwapStore.apply(.init(first: side(a, false), second: nil), number: 1, to: &jason)
        t.equal(jason.status, .waiting, "Jason waits")
        for role in ["a", "b"] {
            var p = role == "a" ? jason : mike
            SwapStore.apply(.init(first: side(a, true), second: side(b, true)), number: 1, to: &p)
            t.equal(p.status, .ready, "both sealed: \(role) can crack it")
            t.equal([p.rounds[0].mine, p.rounds[0].theirs], role == "a" ? ["A", "B"] : ["B", "A"], "the right way round for \(role)")
            p.rounds[0].seen = true
            t.equal(p.status, .open, "then \(role) can ask the next one")
            t.equal(p.rounds.count, 1, "one round, not two")
        }
        // The relay's half alone, with the wrong link, opens nothing.
        t.throwsError("the half without the link opens nothing") {
            _ = try SwapCrypto.open(side(a, true), SwapCrypto.newSecret(), round: 1, slot: .first)
        }
    }

    /// A photo and a voice note, through the relay's two steps.
    static func files(_ t: SelfTest.Context) throws {
        let photo = Data((0..<90_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        for answer in [SwapAnswer(text: "Look", kind: .photo, data: photo), SwapAnswer(kind: .voice, data: photo), SwapAnswer(text: "Just words")] {
            t.equal(try SwapAnswer(packed: answer.packed), answer, "an answer packs and unpacks")
        }
        t.equal(try SwapAnswer(packed: SwapAnswer(text: "\0\u{1}sneaky").packed).kind, nil, "words cannot pretend to be a file")
        t.throwsError("a cut file is refused") { _ = try SwapAnswer(packed: Data([0, 1, 9, 9])) }

        let secret = SwapCrypto.newSecret()
        let a = try SwapCrypto.seal(secret, round: 1, slot: .first, note: SwapNote(from: "Jason", to: "Mike", role: "a", question: "Q?"),
                                    answer: .init(kind: .photo, data: photo))
        let b = try SwapCrypto.seal(secret, round: 1, slot: .second, note: SwapNote(from: "Mike", to: "Jason", role: "b"), answer: .init(text: "B"))
        var jason = SwapPair(secret: secret, role: "b", name: "")
        var got: Data?
        let small = SwapSide(note: b.note, answer: b.answer, half: b.half)
        SwapStore.apply(.init(first: .init(note: a.note, answer: nil, half: a.half, big: true), second: small), number: 1, to: &jason)
        t.check(jason.rounds[0].theirsSealed && jason.rounds[0].theirs == nil, "a photo on its way is not an empty answer")
        SwapStore.apply(.init(first: .init(note: a.note, answer: a.answer, half: a.half), second: small), number: 1, to: &jason) { _, _, mine, data in
            if !mine { got = data }
        }
        t.equal(got, photo, "then the photo arrives whole")
        t.equal(jason.rounds[0].theirsKind, .photo, "and is a photo")
        t.equal(jason.status, .ready, "and it can be cracked")
        t.equal(jason.calledMe, "Mike", "the envelope says who it is for")
        t.equal(try SwapCrypto.openFile(SwapCrypto.lockFile(photo, secret), secret), photo, "the copy on the phone opens")
    }

    /// They opened it and asked the next one before I looked.
    static func noRevealSkipped(_ t: SelfTest.Context) {
        var p = SwapPair(secret: SwapCrypto.newSecret(), role: "a", name: "Mike")
        p.rounds = [SwapRound(number: 1, question: "One?", mineSealed: true, theirsSealed: true, mine: "A", theirs: "B"),
                    SwapRound(number: 2, question: "Two?", theirsSealed: true)]
        t.equal(p.status, .ready, "the first reveal is still mine to crack")
        t.equal(p.current?.number, 1, "and comes first")
        p.rounds[0].seen = true
        t.equal(p.status, .answer, "then the new envelope")
    }

    static func links(_ t: SelfTest.Context) {
        for _ in 0..<20 {
            let secret = SwapCrypto.newSecret()
            t.equal(SwapCrypto.secret(from: SwapCrypto.link(secret)), secret, "a link carries its secret")
        }
        for bad in ["https://sealmessenger.com/swap/", "https://sealmessenger.com/swap/#abc", "https://sealmessenger.com/open/#AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA"] {
            t.check(SwapCrypto.secret(from: URL(string: bad)!) == nil, "not a swap: \(bad)")
        }
    }

    static func questions(_ t: SelfTest.Context) {
        t.check(SwapQuestions.all.count >= 60 && SwapQuestions.groups.count == 5, "plenty, in groups")
        let used = Set(SwapQuestions.all.prefix(20))
        for _ in 0..<20 {
            let three = SwapQuestions.pick(3, not: used)
            t.check(three.count == 3 && Set(three).count == 3 && used.isDisjoint(with: three), "three new ones")
        }
        t.equal(Set(SwapQuestions.all).count, SwapQuestions.all.count, "no question twice")
        t.check(SwapQuestions.all.allSatisfy { $0.count <= SwapCrypto.questionLimit && !$0.contains("\u{2014}") }, "short and plain")
    }
}
