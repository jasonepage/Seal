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
        t.equal(opened.answer, "Café, and you were late.", "the page's answer opens here")
        t.equal(opened.note.from, "Maya", "and so does its note")
        t.throwsError("not in another round") { _ = try SwapCrypto.open(side, secret, round: 2, slot: .second) }
    }

    static func bothOrNeither(_ t: SelfTest.Context) throws {
        let secret = SwapCrypto.newSecret()
        let a = try SwapCrypto.seal(secret, round: 1, slot: .first,
                                    note: SwapNote(from: "Jason", to: "Mike", role: "a", question: "Q?"), answer: "A")
        let b = try SwapCrypto.seal(secret, round: 1, slot: .second,
                                    note: SwapNote(from: "Mike", to: "Jason", role: "b"), answer: "B")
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
        t.equal(Set(SwapQuestions.all).count, SwapQuestions.all.count, "no question twice")
        t.check(SwapQuestions.all.allSatisfy { $0.count <= SwapCrypto.questionLimit && !$0.contains("\u{2014}") }, "short and plain")
    }
}
