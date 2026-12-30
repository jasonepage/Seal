// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

//  KeySwitch.swift
//  Seal
//
//  THE ORDER A RE-SEAL PUBLISHES A NEW ESTATE KEY IN.
//
//  Until 1.4 the new key went live first and the key tables were rewritten
//  in place after it. A seal that stopped between the two left letters that
//  no released key could open, unless the owner came back and sealed again.
//
//  Now the new tables go up beside the old ones under new ids, the vault
//  lists both, and the signed epoch statement comes last. Readers (this app
//  and site/open, in every version) try each listed table and skip the ones
//  that do not open, so whichever epoch is newest, its tables are there.
//  EstateKeyTests cuts this list at every step and opens the letter.

enum KeySwitch {

    enum Step {
        case save(Data, name: String)
        /// Publish a vault statement listing these tables.
        case list([String])
        /// Publish the signed epoch statement: the new key is live.
        case goLive(EpochBody)
    }

    /// `keep` is every table an earlier seal may still need: the published
    /// ones, and any an unfinished seal left behind.
    static func steps(estateID: String, material: Data, body: EpochBody,
                      tables: [RecipientTableWrap], keep: [String]) throws -> [Step] {
        var steps: [Step] = [.save(material, name: EstateNames.epochBlob(estateID, body.epoch))]
        for table in tables {
            steps.append(.save(try EstateEvent.encodeBody(table), name: EstateNames.tableBlob(estateID, table.tableID)))
        }
        steps.append(.list(Set(keep + tables.map(\.tableID)).sorted()))
        steps.append(.goLive(body))
        return steps
    }
}
