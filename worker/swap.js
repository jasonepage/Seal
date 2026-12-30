// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//  worker/swap.js
//
//  THE SWAP'S HALF OF THE RELAY (PRODUCT.md section 20). Two people answer
//  one question; neither reads the other's answer until both are sealed.
//
//  Each answer is locked with two things: the secret in the two people's
//  link, which never comes here, and a random half, which does. The relay
//  encrypts the half into the CloudKit record next to the locked answer and
//  gives it back only when the other answer's record exists. So the relay
//  cannot read an answer (no link), and a person cannot read one early (no
//  half). It stores nothing outside CloudKit and logs nothing.
//
//  What it can do: refuse to deliver, delete a swap, or hand a half out
//  early to somebody who already has the link. site/limits.html says so.

import { utf8, fromUtf8, toB64, fromB64, concat, subtle } from "../site/open/js/bytes.js";
import { hkdf, aesOpen } from "../site/open/js/crypto.js";

const MAX_NOTE = 4 * 1024, MAX_ANSWER = 16 * 1024, MAX_ROUNDS = 8;
const isName = (s) => typeof s === "string" && /^[0-9a-f]{32}$/.test(s);
const isB64 = (s, max) => {
  if (typeof s !== "string" || s.length > max) return false;
  try { return fromB64(s).length >= 28; } catch { return false; }
};
const recordName = (name) => `swap.${name}`;
const no = (status, message, extra = {}) => ({ status, body: { ok: false, message, ...extra } });

// shortcut: the holding key comes from the relay's CloudKit key, so replacing
// that key strands unopened swaps. Give it its own secret before rotating.
const holdingKey = (env) => hkdf(utf8(env.CLOUDKIT_PRIVATE_KEY.trim()), new Uint8Array(0), utf8("seal.swap.relay.v1"));
const holdingAAD = (name, other) => utf8(`seal.swap.held.v1|${name}|${other}`);

async function hold(env, half, name, other) {
  const k = await subtle.importKey("raw", await holdingKey(env), "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  return toB64(concat(iv, new Uint8Array(await subtle.encrypt({ name: "AES-GCM", iv, additionalData: holdingAAD(name, other) }, k, half))));
}

const readPayload = (record) => {
  try {
    const p = JSON.parse(fromUtf8(fromB64(record.fields.payload.value)));
    return typeof p.note === "string" && typeof p.answer === "string" && typeof p.held === "string" ? p : null;
  } catch { return null; }
};

/** POST /relay/swap/seal. Create only: a sealed answer can never be changed. */
export async function swapSeal(wire, env, ck) {
  const { name, other, inbox, note, answer, half } = wire ?? {};
  let key = null;
  try { key = fromB64(half); } catch { /* checked below */ }
  if (!isName(name) || !isName(other) || !isName(inbox) || name === other
      || !isB64(note, MAX_NOTE) || !isB64(answer, MAX_ANSWER) || key?.length !== 32) {
    return no(400, "That was not a sealed answer.");
  }
  const payload = { note, answer, held: await hold(env, key, name, other) };
  const made = await ck.create("GroupInvite", recordName(name), {
    recipient: { value: `swap.${inbox}`, type: "STRING" },
    payload: { value: toB64(utf8(JSON.stringify(payload))), type: "BYTES" },
  });
  if (made.exists) {
    // The same answer sent twice, because the first reply was lost, is fine.
    const [there] = await ck.lookup([recordName(name)]);
    if (readPayload(there)?.answer !== answer) return no(409, "Somebody already sealed this one.", { taken: true });
  }
  return { status: 200, body: { ok: true } };
}

/** POST /relay/swap/read. The locked answers, and the halves once both are in. */
export async function swapRead(wire, env, ck) {
  const rounds = wire?.rounds;
  if (!Array.isArray(rounds) || rounds.length < 1 || rounds.length > MAX_ROUNDS
      || !rounds.every((r) => isName(r?.first) && isName(r?.second) && r.first !== r.second)) {
    return no(400, "That was not a swap.");
  }
  const found = await ck.lookup(rounds.flatMap((r) => [recordName(r.first), recordName(r.second)]));
  const key = await holdingKey(env);
  const out = [];
  for (const [i, r] of rounds.entries()) {
    const records = [found[2 * i], found[2 * i + 1]];
    const [first, second] = records.map(readPayload);
    // Only the relay may make these records. A copy put there by hand from
    // another Apple account has another creator, and unlocks nothing.
    const both = first && second && records[0].created?.userRecordName === records[1].created?.userRecordName;
    const side = async (p, name, other) => {
      if (!p) return null;
      const s = { note: p.note, answer: p.answer };
      if (both) s.half = toB64(await aesOpen(key, fromB64(p.held), holdingAAD(name, other)));
      return s;
    };
    try {
      out.push({ first: await side(first, r.first, r.second), second: await side(second, r.second, r.first) });
    } catch {
      out.push({ first: null, second: null });
    }
  }
  return { status: 200, body: { ok: true, rounds: out } };
}
