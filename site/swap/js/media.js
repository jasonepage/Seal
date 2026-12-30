// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//  media.js
//
//  A photo or a voice note, small enough to send. A photo becomes a JPEG,
//  drawn again, which drops the place and time a camera writes into it. A
//  voice note becomes a WAV file, because browsers do not agree on any
//  smaller kind that an iPhone can play.

import { LIMITS } from "./proto.js";

const RATE = 16000;   // one byte a sample: 30 seconds is 480 KB
const text = (s) => Uint8Array.from(s, (c) => c.charCodeAt(0));

/** Samples from -1 to 1, as a mu-law WAV file. */
export function wav(samples, rate = RATE) {
  const even = samples.length + (samples.length & 1);
  const out = new Uint8Array(58 + even), v = new DataView(out.buffer);
  out.set(text("RIFF"), 0); v.setUint32(4, 50 + even, true); out.set(text("WAVEfmt "), 8);
  v.setUint32(16, 18, true); v.setUint16(20, 7, true); v.setUint16(22, 1, true);
  v.setUint32(24, rate, true); v.setUint32(28, rate, true); v.setUint16(32, 1, true); v.setUint16(34, 8, true);
  out.set(text("fact"), 38); v.setUint32(42, 4, true); v.setUint32(46, samples.length, true);
  out.set(text("data"), 50); v.setUint32(54, samples.length, true);
  out.fill(0xff, 58);
  for (let i = 0; i < samples.length; i++) {
    let s = Math.round(Math.max(-1, Math.min(1, samples[i])) * 32635);
    const sign = s < 0 ? 0x80 : 0;
    s = Math.abs(s) + 132;
    const exponent = Math.max(0, 31 - Math.clz32(s) - 7);
    out[58 + i] = ~(sign | exponent << 4 | s >> (exponent + 3) & 15);
  }
  return out;
}

export async function photo(file) {
  let picture;
  try { picture = await createImageBitmap(file); } catch { throw new Error("That photo would not open. Pick a different one."); }
  for (const side of [1600, 1200, 900, 600]) {
    const by = Math.min(1, side / Math.max(picture.width, picture.height));
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1, Math.round(picture.width * by));
    canvas.height = Math.max(1, Math.round(picture.height * by));
    canvas.getContext("2d").drawImage(picture, 0, 0, canvas.width, canvas.height);
    for (const quality of [0.75, 0.55, 0.4]) {
      const blob = await new Promise((r) => canvas.toBlob(r, "image/jpeg", quality));
      if (blob && blob.size <= LIMITS.media) return new Uint8Array(await blob.arrayBuffer());
    }
  }
  throw new Error("That photo is too big to send. Pick a different one.");
}

/** Starts listening. `stop()` ends it and gives back the file. */
export async function listen() {
  let stream;
  try { stream = await navigator.mediaDevices.getUserMedia({ audio: true }); }
  catch { throw new Error("The microphone is off for this page. Allow it in your browser and try again."); }
  const recorder = new MediaRecorder(stream), parts = [];
  recorder.ondataavailable = (e) => parts.push(e.data);
  recorder.start();
  const quiet = () => { for (const t of stream.getTracks()) t.stop(); };
  return {
    async stop() {
      await new Promise((r) => { recorder.onstop = r; recorder.stop(); });
      quiet();
      try {
        const context = new OfflineAudioContext(1, 1, RATE);
        const heard = await context.decodeAudioData(await new Blob(parts).arrayBuffer());
        const length = Math.min(Math.ceil(heard.duration * RATE), LIMITS.seconds * RATE);
        const mix = new OfflineAudioContext(1, length, RATE), source = mix.createBufferSource();
        source.buffer = heard; source.connect(mix.destination); source.start();
        return wav((await mix.startRendering()).getChannelData(0));
      } catch { throw new Error("That did not record. Try again, or type it."); }
    },
  };
}

/** Something to look at or listen to. */
export function player(kind, data) {
  const riff = data[0] === 0x52 && data[1] === 0x49;
  const url = URL.createObjectURL(new Blob([data], { type: kind === "photo" ? "image/jpeg" : riff ? "audio/wav" : "audio/mp4" }));
  return kind === "photo"
    ? Object.assign(document.createElement("img"), { src: url, alt: "Photo", className: "media" })
    : Object.assign(document.createElement("audio"), { src: url, controls: true, className: "media" });
}
