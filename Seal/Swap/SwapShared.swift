// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import WidgetKit

//  SwapShared.swift
//  Seal (the app side)
//
//  What the widget may know: the names on the envelopes waiting for this
//  person, and a tag to open each by. Never the question, an answer, or the
//  link. SealWidget/SwapShared.swift reads it; keep the keys the same.

struct SwapWaiting: Codable, Equatable {
    let name: String
    /// The other person has sealed and this one has not. Otherwise both
    /// have, and it is ready to crack open.
    let answer: Bool
    let tag: String
}

enum SwapShared {
    static let key = "seal.swap.waiting"
    static let widgetKind = "SealSwapWidget"

    static func record(_ waiting: [SwapWaiting]) {
        guard let d = UserDefaults(suiteName: CheckInShared.groupID),
              let data = try? JSONEncoder().encode(waiting) else { return }
        let old = d.data(forKey: key).flatMap { try? JSONDecoder().decode([SwapWaiting].self, from: $0) }
        guard old != waiting else { return }
        d.set(data, forKey: key)
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }
}
