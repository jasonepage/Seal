// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

//  SwapShared.swift
//  SealWidget (the reader)
//
//  The names on the envelopes waiting, and nothing else. Keys mirror
//  Seal/Swap/SwapShared.swift.

struct SwapWaiting: Codable {
    let name: String
    /// True: they sealed, this person has not. False: ready to crack open.
    let answer: Bool
    let tag: String
}

enum SwapShared {
    static let key = "seal.swap.waiting"
    static let widgetKind = "SealSwapWidget"

    static func read() -> [SwapWaiting] {
        UserDefaults(suiteName: CheckInShared.groupID)?.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([SwapWaiting].self, from: $0) } ?? []
    }
}
