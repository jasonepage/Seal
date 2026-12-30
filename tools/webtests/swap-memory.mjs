// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//  swap-memory.mjs
//
//  Enough of CloudKit, in memory, for the relay's swap routes.

export class MemoryCloudKit {
  records = new Map();
  async lookup(names) { return names.map((n) => this.records.get(n) ?? null); }
  async create(recordType, recordName, fields) {
    if (this.records.has(recordName)) return { exists: true };
    this.records.set(recordName, { recordName, recordType, fields, created: { userRecordName: "_relay" } });
    return { created: true };
  }
}
