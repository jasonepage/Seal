// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CryptoKit

//  SwapCrypto.swift
//  Seal
//
//  THE SWAP'S FORMAT (PRODUCT.md section 20). site/swap/js/proto.js is the
//  same thing in JavaScript; both pass one vector (SwapTests.swift,
//  tools/webtests/swap.test.mjs). Change one, change the other.
//
//  Two people share one 32 byte secret. Every record name and key comes
//  from it. An answer needs the secret AND a random half the relay holds
//  until both answers are in (worker/swap.js), so the relay cannot read an
//  answer and neither person can read one early.

/// What both people can see before either answer opens.
struct SwapNote: Codable, Hashable {
    let from: String
    let to: String
    let role: String
    var question: String?
}

/// One side of a round as the relay returns it. `half` only once both are in.
struct SwapSide: Codable {
    let note: Data
    let answer: Data
    var half: Data?
}

/// What POST /relay/swap/seal takes.
struct SwapSealRequest: Codable {
    let name: String
    let other: String
    let inbox: String
    let note: Data
    let answer: Data
    let half: Data
}

enum SwapCrypto {
    static let nameLimit = 60, questionLimit = 200, answerLimit = 2000

    enum Slot: String { case first, second }

    static func newSecret() -> Data { random32() }

    private static func random32() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    private static func label(_ s: String) -> Data { Data("seal.swap.v1|\(s)".utf8) }

    private static func derive(_ ikm: Data, _ s: String, count: Int = 32) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm), info: label(s), outputByteCount: count)
    }
    private static func hex(_ key: SymmetricKey) -> String {
        key.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
    }

    static func name(_ secret: Data, _ round: Int, _ slot: Slot) -> String {
        hex(derive(secret, "name|\(round)|\(slot.rawValue)", count: 16))
    }
    /// Where records for one side land, so a phone is only woken by the other side.
    static func inbox(_ secret: Data, role: String) -> String {
        hex(derive(secret, "inbox|\(role)", count: 16))
    }

    static func seal(_ secret: Data, round: Int, slot: Slot, note: SwapNote, answer: String) throws -> SwapSealRequest {
        let half = random32()
        func box(_ plain: Data, _ key: SymmetricKey, _ part: String) throws -> Data {
            // The default nonce is 12 bytes, so there is always a combined form.
            try AES.GCM.seal(plain, using: key, authenticating: label("\(round)|\(slot.rawValue)|\(part)")).combined!
        }
        return SwapSealRequest(
            name: name(secret, round, slot),
            other: name(secret, round, slot == .first ? .second : .first),
            inbox: inbox(secret, role: note.role == "a" ? "b" : "a"),
            note: try box(JSONEncoder().encode(note), derive(secret, "note"), "note"),
            answer: try box(Data(answer.utf8), derive(secret + half, "answer"), "answer"),
            half: half)
    }

    /// `answer` is nil until both are sealed.
    static func open(_ side: SwapSide, _ secret: Data, round: Int, slot: Slot) throws -> (note: SwapNote, answer: String?) {
        func unbox(_ data: Data, _ key: SymmetricKey, _ part: String) throws -> Data {
            try AES.GCM.open(.init(combined: data), using: key, authenticating: label("\(round)|\(slot.rawValue)|\(part)"))
        }
        let note = try JSONDecoder().decode(SwapNote.self, from: unbox(side.note, derive(secret, "note"), "note"))
        guard let half = side.half else { return (note, nil) }
        return (note, String(decoding: try unbox(side.answer, derive(secret + half, "answer"), "answer"), as: UTF8.self))
    }

    // MARK: - The link

    static func link(_ secret: Data) -> URL {
        let s = secret.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return SwapRelay.site.appending(path: "swap/").appending(fragment: s)
    }

    static func secret(from url: URL) -> Data? {
        guard url.path().hasPrefix("/swap"), var s = url.fragment() else { return nil }
        s = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        guard let data = Data(base64Encoded: s), data.count == 32 else { return nil }
        return data
    }
}

private extension URL {
    func appending(fragment: String) -> URL {
        var c = URLComponents(url: self, resolvingAgainstBaseURL: false)!
        c.fragment = fragment
        return c.url!
    }
}
