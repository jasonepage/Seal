// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//  proto.js
//
//  The Swap's format (PRODUCT.md section 20). Seal/Swap/SwapCrypto.swift is
//  the same thing in Swift; both pass the vector in tools/webtests/swap.test.mjs
//  and Seal/SelfTest/SwapTests.swift. Change one, change the other.
//
//  Two people share one 32 byte secret, carried after the # of the link, so
//  no server ever sees it. Every name and key comes from it. An answer needs
//  the secret AND a random half the relay holds until both answers are in.

import { utf8, fromUtf8, toHex, fromB64, toB64, fromB64url, concat, subtle } from "../../open/js/bytes.js";
import { hkdf, aesOpen } from "../../open/js/crypto.js";

export const LIMITS = Object.freeze({ name: 60, question: 200, answer: 2000, media: 500 * 1024, seconds: 30 });

/* What is inside an answer. Words alone are plain UTF-8. A photo (JPEG) or a
   voice note is a 0 byte, the kind, the words' length in two bytes, the
   words, then the file. */
const KINDS = ["", "photo", "voice"];
export function packAnswer(answer) {
  const { text = "", kind = "", data } = typeof answer === "string" ? { text: answer } : answer;
  const words = utf8(text.replace(/^\0+/, ""));
  if (!kind) return words;
  return concat(Uint8Array.of(0, KINDS.indexOf(kind), words.length >> 8, words.length & 255), words, data);
}
export function unpackAnswer(bytes) {
  if (bytes[0] !== 0) return { text: fromUtf8(bytes), kind: "", data: null };
  const kind = KINDS[bytes[1]], end = 4 + (bytes[2] << 8 | bytes[3]);
  if (!kind || end > bytes.length) throw new Error("not an answer");
  return { text: fromUtf8(bytes.subarray(4, end)), kind, data: bytes.subarray(end) };
}

const label = (s) => utf8(`seal.swap.v1|${s}`);
const derive = (secret, s, length = 32) => hkdf(secret, new Uint8Array(0), label(s), length);

/** The secret in a link's fragment, or null. */
export function secretFrom(fragment) {
  try {
    const s = fromB64url(String(fragment).replace(/^#/, ""));
    return s.length === 32 ? s : null;
  } catch { return null; }
}

export const nameOf = async (secret, round, slot) => toHex(await derive(secret, `name|${round}|${slot}`, 16));
/** Where records for one side land, so a phone is only woken by the other side. */
export const inboxOf = async (secret, role) => toHex(await derive(secret, `inbox|${role}`, 16));

async function aesSeal(key, plain, aad) {
  const k = await subtle.importKey("raw", key, "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  return concat(iv, new Uint8Array(await subtle.encrypt({ name: "AES-GCM", iv, additionalData: aad }, k, plain)));
}
const answerKey = (secret, half) => derive(concat(secret, half), "answer");

/** What POST /relay/swap/seal takes. `note` is { from, to, role, question }. */
export async function sealRequest(secret, round, slot, note, answer) {
  const half = crypto.getRandomValues(new Uint8Array(32));
  const other = slot === "first" ? "second" : "first";
  return {
    name: await nameOf(secret, round, slot),
    other: await nameOf(secret, round, other),
    inbox: await inboxOf(secret, note.role === "a" ? "b" : "a"),
    note: toB64(await aesSeal(await derive(secret, "note"), utf8(JSON.stringify(note)), label(`${round}|${slot}|note`))),
    answer: toB64(await aesSeal(await answerKey(secret, half), packAnswer(answer), label(`${round}|${slot}|answer`))),
    half: toB64(half),
  };
}

/** One side of a round as the relay returned it. `answer` is null until both are sealed; `big` says ask for this round by itself. */
export async function openSide(secret, round, slot, side) {
  if (!side) return null;
  const note = JSON.parse(fromUtf8(await aesOpen(await derive(secret, "note"), fromB64(side.note), label(`${round}|${slot}|note`))));
  if (!side.half || !side.answer) return { note, answer: null, big: !!(side.half && side.big) };
  const key = await answerKey(secret, fromB64(side.half));
  return { note, answer: unpackAnswer(await aesOpen(key, fromB64(side.answer), label(`${round}|${slot}|answer`))) };
}
