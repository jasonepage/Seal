// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//  swap.test.mjs
//
//  The Swap end to end: the page's own code, through the real relay code,
//  onto an in-memory CloudKit. Neither side reads early, both read after,
//  nobody changes a sealed answer, and the app's vector opens here.
//
//      node tools/webtests/swap.test.mjs

import { readFileSync } from "node:fs";
import { sealRequest, openSide, nameOf, inboxOf, secretFrom } from "../../site/swap/js/proto.js";
import { QUESTIONS } from "../../site/swap/js/questions.js";
import { relaySwap } from "../../worker/index.js";
import { toB64url } from "../../site/open/js/bytes.js";
import { MemoryCloudKit } from "./swap-memory.mjs";

let checks = 0;
const failures = [];
const check = (ok, name) => { checks++; if (!ok) failures.push(name); };

const env = { ALLOWED_ORIGIN: "https://sealmessenger.com", CLOUDKIT_PRIVATE_KEY: "test key" };
const ck = new MemoryCloudKit();
async function post(path, body, { origin = env.ALLOWED_ORIGIN, e = env } = {}) {
  const res = await relaySwap(new Request(`https://sealmessenger.com/relay/swap/${path}`, {
    method: "POST", headers: { Origin: origin }, body: typeof body === "string" ? body : JSON.stringify(body),
  }), e, { server: ck });
  return { status: res.status, ...(await res.json()) };
}
const secret = crypto.getRandomValues(new Uint8Array(32));
const read = async (n, s = secret) => (await post("read", { rounds: [{ first: await nameOf(s, n, "first"), second: await nameOf(s, n, "second") }] })).rounds[0];
const q = QUESTIONS[0];

// A seals first.
const a = await sealRequest(secret, 1, "first", { from: "Jason", to: "Mike", role: "a", question: q }, "You were loud.");
check((await post("seal", a)).ok, "the first answer seals");
let r = await read(1);
let side = await openSide(secret, 1, "first", r.first);
check(side.note.to === "Mike" && side.note.question === q, "Mike sees the envelope with his name and the question");
check(side.answer === null && !r.first.half && r.second === null, "and cannot read the answer");
check(!JSON.stringify([...ck.records.values()]).includes("loud"), "nothing stored is readable");
check(ck.records.get(`swap.${a.name}`).fields.recipient.value === `swap.${await inboxOf(secret, "b")}`, "only the other side is woken");

// Nobody gets the half by asking a different way.
const junk = "0".repeat(32);
r = (await post("read", { rounds: [{ first: a.name, second: junk }] })).rounds[0];
check(!r.first?.half, "no half against an empty partner");
const other = crypto.getRandomValues(new Uint8Array(32));
const decoy = await sealRequest(other, 1, "first", { from: "x", to: "x", role: "b" }, "x");
await post("seal", decoy);
r = (await post("read", { rounds: [{ first: a.name, second: decoy.name }] })).rounds[0];
check(!r.first?.half, "no half against somebody else's answer");
check((await post("read", { rounds: [{ first: a.name, second: a.name }] })).status === 400, "no half against itself");

// A record put there by another Apple account unlocks nothing.
const b = await sealRequest(secret, 1, "second", { from: "Mike", to: "Jason", role: "b" }, "You were quiet.");
const forged = structuredClone(ck.records.get(`swap.${a.name}`));
ck.records.set(`swap.${b.name}`, { ...forged, recordName: `swap.${b.name}`, created: { userRecordName: "_someone" } });
check(!(await read(1)).first?.half, "a record made around the relay unlocks nothing");
ck.records.delete(`swap.${b.name}`);

// A sealed answer cannot change, and a lost reply can be retried.
check((await post("seal", a)).ok, "the same answer again is fine");
const changed = await sealRequest(secret, 1, "first", { from: "Jason", to: "Mike", role: "a", question: q }, "Changed.");
check((await post("seal", changed)).taken === true, "a different answer in the same place is refused");

// B seals. Both open for both, at once.
check((await post("seal", b)).ok, "the second answer seals");
r = await read(1);
check((await openSide(secret, 1, "first", r.first)).answer === "You were loud.", "the first answer opens");
check((await openSide(secret, 1, "second", r.second)).answer === "You were quiet.", "the second answer opens");

// Either side starts round 2, and round 1's halves do not open it.
const b2 = await sealRequest(secret, 2, "first", { from: "Mike", to: "Jason", role: "b", question: "Mine?" }, "Two.");
check((await post("seal", b2)).ok, "the other person picks the next question");
check((await openSide(secret, 2, "first", (await read(2)).first)).answer === null, "round 2 starts sealed");

// Refusals.
check((await post("seal", a, { origin: "https://evil.example" })).status === 403, "another site is refused");
check((await post("seal", "nope")).status === 400, "junk is refused");
check((await post("seal", { ...a, half: "AAAA" })).status === 400, "a short half is refused");
check((await post("seal", { ...a, answer: "A".repeat(20_000) })).status === 400, "a huge answer is refused");
check((await post("seal", a, { e: { ...env, SWAP_LIMIT: { limit: async () => ({ success: false }) } } })).status === 429, "the limit holds");
check((await post("read", { rounds: [] })).status === 400, "an empty read is refused");

// Links.
check(secretFrom("#" + toB64url(secret))?.length === 32, "a link's secret reads back");
check(secretFrom("#short") === null && secretFrom("") === null && secretFrom("#%%") === null, "a broken link is said to be broken");

// The app and the page hold one format and one list of questions.
const vector = JSON.parse(readFileSync(new URL("./swap-vector.json", import.meta.url)));
const vs = secretFrom(vector.secret);
check(await nameOf(vs, 3, "second") === vector.name, "vector: record name");
check(await inboxOf(vs, "a") === vector.inbox, "vector: inbox");
side = await openSide(vs, 3, "second", vector.side);
check(side.answer === vector.answer && side.note.from === vector.from, "vector: the answer opens");
const swift = readFileSync(new URL("../../Seal/Swap/SwapQuestions.swift", import.meta.url), "utf8");
const list = [...swift.matchAll(/^ {8}"(.*)",$/gm)].map((m) => m[1]);
check(JSON.stringify(list) === JSON.stringify(QUESTIONS), "the app and the page ask the same questions");
const tests = readFileSync(new URL("../../Seal/SelfTest/SwapTests.swift", import.meta.url), "utf8");
check([vector.secret, vector.name, vector.inbox, vector.side.note, vector.side.answer, vector.side.half].every((v) => tests.includes(v)), "the app tests the same vector");

for (const f of failures) console.log("FAIL", f);
console.log(`${checks} checks, ${failures.length} failures`);
process.exit(failures.length ? 1 : 0);
