// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//  swap.js
//
//  The Swap for somebody without Seal (PRODUCT.md section 20). The link is
//  everything: it holds the secret after the #, which a browser never sends,
//  and this page keeps nothing on the device. The person here is always "b",
//  the one who was invited. Same rules as Seal/Swap/SwapStore.swift.

import { secretFrom, nameOf, sealRequest, openSide, LIMITS } from "./proto.js";
import { GROUPS, QUESTIONS } from "./questions.js";
import { photo, listen, player } from "./media.js";

const app = document.getElementById("app");
const envelope = document.getElementById("envelope");
const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
const secret = secretFrom(location.hash);
const me = "b";
/** The newest round: { n, question, them, mine, theirs, iSealed, theySealed },
    and the one before it as `last`, so no reveal is ever skipped. */
let current = null;
let reading = null;      // the open round on screen, kept until they move on
let shown = "";          // what is on screen, so polling never redraws under somebody typing
let lastTry = null;      // the same bytes again after a lost reply

const h = (tag, props = {}, ...kids) => {
  const el = Object.assign(document.createElement(tag), props);
  el.append(...kids.filter((k) => k !== null && k !== undefined));
  return el;
};
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const trim = (s, n) => [...String(s ?? "").trim()].slice(0, n).join("");

async function post(path, body) {
  const res = await fetch(`/relay/swap/${path}`, { method: "POST", body: JSON.stringify(body), cache: "no-store" });
  const json = await res.json().catch(() => null);
  if (!json) throw new Error("That did not go through. Nothing is lost. Try again in a moment.");
  return json;
}

const names = async (n) => ({ first: await nameOf(secret, n, "first"), second: await nameOf(secret, n, "second") });
const sidesOf = async (n, r) => [await openSide(secret, n, "first", r.first), await openSide(secret, n, "second", r.second)].filter(Boolean);

async function load() {
  let from = current?.n ?? 1, found = current;
  for (;;) {
    const numbers = Array.from({ length: 8 }, (_, i) => from + i);
    const rounds = await Promise.all(numbers.map(names));
    const answer = await post("read", { rounds });
    if (!answer.ok) throw new Error(answer.message);
    for (const [i, r] of answer.rounds.entries()) {
      if (!r.first) continue;
      const n = numbers[i];
      if (n === current?.n && stateOf(current) === "open") continue;   // already here
      let sides = await sidesOf(n, r);
      if (sides.some((s) => s.big)) {
        // A photo or voice note only comes when its round is asked for alone.
        const alone = await post("read", { rounds: [await names(n)] });
        if (!alone.ok) throw new Error(alone.message);
        sides = await sidesOf(n, alone.rounds[0]);
      }
      const mine = sides.find((s) => s.note.role === me), theirs = sides.find((s) => s.note.role !== me);
      found = {
        n, last: found && found.n < n ? { ...found, last: null } : found?.last ?? null, question: trim(sides[0].note.question, LIMITS.question),
        them: trim(theirs?.note.from ?? mine?.note.to, LIMITS.name) || "Somebody",
        name: trim(theirs?.note.to ?? mine?.note.from, LIMITS.name) || "You",
        iSealed: !!mine, theySealed: !!theirs, mine: mine?.answer ?? null, theirs: theirs?.answer ?? null,
      };
    }
    if (!answer.rounds.at(-1).first) return found;
    from += 8;
  }
}

const stateOf = (r) => (!r ? "none" : r.mine !== null && r.theirs !== null ? "open" : r.iSealed ? "waiting" : "answer");

function show(...nodes) { app.replaceChildren(...nodes); }
function wax(name) { for (const s of envelope.querySelectorAll("span")) s.textContent = [...name][0]?.toUpperCase() ?? ""; }

function sealForm(button, fields, answer, onSeal) {
  const error = h("p", { className: "error", role: "alert" });
  const go = h("button", { type: "submit", disabled: true }, button);
  const form = h("form", {}, ...fields, error, go);
  const words = () => [...form.querySelectorAll("textarea.needed")];
  const check = () => { go.disabled = answer.busy || !answer.value() || words().some((t) => !t.value.trim()); };
  form.addEventListener("input", check);
  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    if (go.disabled) return;
    go.disabled = true; error.textContent = ""; go.textContent = "Sealing";
    try { await onSeal(answer.value()); buzz(30); }
    catch (err) { error.textContent = err instanceof TypeError ? "You are not online. Your answer is still here. Get a signal and try again." : err.message; }
    go.textContent = button; check();
  });
  form.check = answer.changed = check;
  return form;
}
const area = (label, maxLength, props = {}) => h("label", {}, label, h("textarea", { maxLength, ...props }));
const small = (text, onclick, props = {}) => h("button", { type: "button", className: "chip", onclick, ...props }, text);
const buzz = (ms) => { if (!still) navigator.vibrate?.(ms); };

/** Words, and one photo or one voice note if they want. */
function answerBox(label) {
  const words = area(label, LIMITS.answer), slot = h("div"), problem = h("p", { className: "error", role: "alert" });
  const box = { file: null, busy: false, changed() {}, node: h("div", {}, words, slot, problem) };
  const file = h("input", { type: "file", accept: "image/*", hidden: true });
  const put = (kind, data) => { box.file = data ? { kind, data } : null; draw(); box.changed(); };
  const attempt = async (work) => { problem.textContent = ""; try { await work(); } catch (e) { problem.textContent = e.message; put(); } };
  file.addEventListener("change", () => file.files[0] && attempt(async () => put("photo", await photo(file.files[0]))));

  async function record() {
    slot.replaceChildren(h("p", { className: "dim" }, "Getting the microphone. Allow it if your browser asks."));
    const mic = await listen();
    let left = LIMITS.seconds, over = false;
    const finish = () => attempt(async () => {
      if (over) return;
      over = true; clearInterval(clock); stop.disabled = true; stop.textContent = "Saving";
      const data = await mic.stop();
      box.busy = false;
      put("voice", data);
    }).finally(() => { box.busy = false; box.changed(); });
    const stop = small(`Stop. ${left} seconds left`, finish, { className: "chip on" });
    const clock = setInterval(() => { left -= 1; stop.textContent = `Stop. ${left} seconds left`; if (left <= 0) finish(); }, 1000);
    box.busy = true; box.changed();
    slot.replaceChildren(h("div", { className: "chips" }, stop));
  }
  function draw() {
    if (box.file) {
      slot.replaceChildren(player(box.file.kind, box.file.data), h("div", { className: "chips" }, small("Take it out", () => put())));
      return;
    }
    file.value = "";
    slot.replaceChildren(h("div", { className: "chips" }, small("Add a photo", () => file.click()),
      globalThis.MediaRecorder && navigator.mediaDevices ? small("Say it instead", () => attempt(record)) : null, file));
  }
  draw();
  box.value = () => {
    const text = trim(words.querySelector("textarea").value, LIMITS.answer);
    return text || box.file ? { text, ...(box.file ?? {}) } : null;
  };
  return box;
}

async function seal(n, slot, question, answer) {
  const key = JSON.stringify([n, slot, question, answer.text, answer.kind ?? ""]);
  if (lastTry?.key !== key || lastTry.data !== answer.data) {
    const note = { from: current.name, to: current.them, role: me, ...(question ? { question } : {}) };
    lastTry = { key, data: answer.data, request: await sealRequest(secret, n, slot, note, answer) };
  }
  const res = await post("seal", lastTry.request);
  if (res.taken) {
    await refresh();
    throw new Error(slot === "first" ? `${current.them} asked you something first. Answer theirs, then ask yours.` : "Somebody already answered this with your link. Ask for a new one.");
  }
  if (!res.ok) throw new Error(res.message);
  lastTry = null;
  reading = null;
  await refresh();
}

const getSeal = () => h("a", { className: "button quiet", href: "https://apps.apple.com/app/id6779471126" }, "Get Seal for iPhone");

/** A nudge, without the link: they started the swap, so it is already in
    their app, and in a browser this link would treat them as the guest. */
function nudge(them) {
  const text = `${them}, I sealed an answer for you. Open Seal and answer to see it.`;
  const button = h("button", { type: "button", onclick: async () => {
    try {
      if (navigator.share) return await navigator.share({ text });
      await navigator.clipboard.writeText(text);
      button.textContent = "Copied. Paste it to them.";
    } catch (e) { if (e.name !== "AbortError") button.textContent = `Could not share. Text ${them} yourself.`; }
  } }, `Nudge ${them}`);
  return button;
}

const side = (who, answer, kind) => h("div", { className: `answer rise ${kind}` }, h("b", {}, who),
  answer.kind ? player(answer.kind, answer.data) : null, answer.text ? h("p", {}, answer.text) : null);

/** The round before, for somebody who was away when it opened. */
const before = (r) => (r.last && stateOf(r.last) === "open"
  ? h("details", {}, h("summary", {}, "See how the last one opened"), h("h2", {}, r.last.question), side(r.last.them, r.last.theirs, "theirs"), side("You", r.last.mine, "mine"))
  : null);

function rattle(ms = 20) {
  buzz(ms);
  if (!still) envelope.animate([0, -4, 4, -3, 3, 0].map((d) => ({ rotate: `${d}deg` })), { duration: 280 });
}

const screens = {
  none() {
    show(h("h1", {}, "There is no envelope here."), h("p", { className: "dim" }, "The link may be cut short. Ask them to send it again."),
      h("a", { className: "button", href: "/" }, "See what Seal is"));
  },
  answer(r) {
    wax(r.them);
    document.title = `${r.them} sealed something for you`;
    const answer = answerBox("Your answer");
    show(...[h("h1", {}, `${r.name}, ${r.them} sealed something for you.`),
      h("p", { className: "brass" }, "Answer the same question and both open."), h("h2", {}, r.question),
      sealForm("Seal my answer", [answer.node], answer, (a) => seal(r.n, "second", null, a)),
      h("p", { className: "dim" }, `${r.them} cannot see yours until you seal it, and you cannot change it after.`), before(r)].filter(Boolean));
  },
  waiting(r) {
    wax(r.name);
    document.title = `Sealed. Waiting for ${r.them}`;
    show(...[h("h1", {}, "Sealed."), h("p", { className: "brass" }, `Now ${r.them} has to answer. It cracks open the second they do.`),
      h("h2", {}, r.question), nudge(r.them), getSeal(),
      h("p", { className: "dim" }, "Keep this page open, or come back to this link. With Seal on your iPhone, your phone tells you."), before(r)].filter(Boolean));
  },
  async open(r, fresh) {
    wax(r.them);
    document.title = fresh ? `You and ${r.them} both answered` : `You and ${r.them}, opened`;
    if (fresh) {
      const go = h("button", { type: "button" }, "Crack the seal");
      show(h("p", { className: "brass" }, "You both answered. Tap to crack it open."), h("h2", {}, r.question), go);
      envelope.classList.add("ready");
      await new Promise((done) => { go.onclick = envelope.onclick = done; });
      envelope.onclick = null;
      envelope.classList.remove("ready");
      show(h("h2", {}, r.question));
      scrollTo(0, 0);
      if (!still) for (const ms of [15, 30, 50]) { rattle(ms); await wait(300); }
      buzz(120);
    }
    envelope.classList.add("cracked");
    if (fresh && !still) await wait(600);
    document.title = `You and ${r.them}, opened`;
    show(h("h2", {}, r.question), side(r.them, r.theirs, "theirs"), side("You", r.mine, "mine"), h("div", { id: "next" }),
      getSeal(),
      h("p", { className: "dim" }, `Keep this link. ${r.them}'s next question shows up here. With Seal on your iPhone, open the link again and your phone tells you.`));
    offerNext(r);
  },
  asking(r, first) {
    let group = null;
    const pick = () => { const list = group?.[1] ?? QUESTIONS; return list[Math.floor(Math.random() * list.length)]; };
    const question = area("The question", LIMITS.question, { className: "short needed", value: first ?? pick() });
    const answer = answerBox("Your answer first");
    const chips = h("div", { className: "chips" });
    const another = () => { question.querySelector("textarea").value = pick(); form.check(); buzz(10); };
    const draw = () => chips.replaceChildren(...[null, ...GROUPS].map((g) =>
      small(g ? g[0] : "Surprise me", () => { group = g; draw(); another(); }, { className: g === group ? "chip on" : "chip" })));
    const form = sealForm("Seal my answer", [chips, question,
      h("button", { type: "button", className: "quiet", onclick: another }, "Next question"),
      answer.node], answer, (a) => seal(current.n + 1, "first", trim(question.querySelector("textarea").value, LIMITS.question), a));
    draw();
    show(h("h1", {}, `Ask ${r.them}`), h("p", { className: "brass" }, `Answer it first. ${r.them} has to answer to see yours.`), form);
  },
};

/** Under an open swap: their next envelope if it is here, or three to ask. */
function offerNext(r) {
  const slot = document.getElementById("next");
  if (!slot) return;
  if (current.n > r.n) {
    slot.replaceChildren(h("button", { type: "button", onclick: () => { reading = null; draw(); } }, `${r.them} sent the next one. See it`));
    return;
  }
  const ask = (q) => { reading = null; shown = "asking"; screens.asking(r, q); };
  const ideas = GROUPS.map(([, list]) => list[Math.floor(Math.random() * list.length)]).filter((q) => q !== r.question)
    .sort(() => Math.random() - 0.5).slice(0, 3);
  slot.replaceChildren(h("h3", {}, `Ask ${r.them} next`),
    ...ideas.map((q) => h("button", { type: "button", className: "idea", onclick: () => ask(q) }, q)),
    h("button", { type: "button", onclick: () => ask() }, "More questions"));
}

const keyOf = (r) => (r ? `${r.n}|${stateOf(r)}` : "none");

async function draw() {
  shown = keyOf(current);
  if (stateOf(current) !== "open") envelope.classList.remove("cracked");
  else { envelope.classList.remove("cracked"); reading = current; }
  scrollTo(0, 0);   // the envelope is the show
  await screens[stateOf(current)](current, true);
}

async function refresh() {
  const was = keyOf(current);
  current = await load();
  const now = keyOf(current);
  if (now === was && shown) return;
  if (now === shown) return;
  // Still looking at the last one: say the next is here, do not take it away.
  if (reading && current.n > reading.n) return offerNext(reading);
  await draw();
}

envelope.addEventListener("click", () => { if (!envelope.classList.contains("cracked")) rattle(); });

async function run() {
  if (!secret) return screens.none();
  for (;;) {
    if (!document.hidden) {
      try { await refresh(); }
      catch (e) {
        if (!current) show(h("h1", {}, "Could not get your envelope."), h("p", { className: "dim" }, e instanceof TypeError ? "You are not online. This page keeps trying." : e.message));
      }
    }
    await wait(3000);
  }
}
addEventListener("hashchange", () => location.reload());
run();
