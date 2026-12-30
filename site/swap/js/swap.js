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
import { QUESTIONS } from "./questions.js";

const app = document.getElementById("app");
const envelope = document.getElementById("envelope");
const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
const secret = secretFrom(location.hash);
const me = "b";
/** The newest round: { n, question, them, mine, theirs, iSealed, theySealed }. */
let current = null;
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
  if (!json) throw new Error("Seal did not answer. Try again in a moment.");
  return json;
}

async function load() {
  let from = current?.n ?? 1, found = current;
  for (;;) {
    const numbers = Array.from({ length: 8 }, (_, i) => from + i);
    const rounds = await Promise.all(numbers.map(async (n) => ({ first: await nameOf(secret, n, "first"), second: await nameOf(secret, n, "second") })));
    const answer = await post("read", { rounds });
    if (!answer.ok) throw new Error(answer.message);
    for (const [i, r] of answer.rounds.entries()) {
      if (!r.first) continue;
      const n = numbers[i];
      const sides = [await openSide(secret, n, "first", r.first), await openSide(secret, n, "second", r.second)].filter(Boolean);
      const mine = sides.find((s) => s.note.role === me), theirs = sides.find((s) => s.note.role !== me);
      found = {
        n, question: trim(sides[0].note.question, LIMITS.question),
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

function sealForm(button, fields, onSeal) {
  const error = h("p", { className: "error", role: "alert" });
  const go = h("button", { type: "submit", disabled: true }, button);
  const form = h("form", {}, ...fields, error, go);
  const inputs = () => [...form.querySelectorAll("textarea")];
  const check = () => { go.disabled = inputs().some((t) => !t.value.trim()); };
  form.addEventListener("input", check);
  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    go.disabled = true; error.textContent = ""; go.textContent = "Sealing";
    try { await onSeal(...inputs().map((t) => t.value)); }
    catch (err) { error.textContent = err instanceof TypeError ? "No connection. Your words are still here. Try again." : err.message; }
    go.textContent = button; check();
  });
  form.check = check;
  return form;
}
const area = (label, maxLength, props = {}) => h("label", {}, label, h("textarea", { maxLength, ...props }));

async function seal(n, slot, question, text) {
  const answer = trim(text, LIMITS.answer);
  const key = JSON.stringify([n, slot, question, answer]);
  if (lastTry?.key !== key) {
    const note = { from: current.name, to: current.them, role: me, ...(question ? { question } : {}) };
    lastTry = { key, request: await sealRequest(secret, n, slot, note, answer) };
  }
  const res = await post("seal", lastTry.request);
  if (res.taken) {
    await refresh();
    throw new Error(slot === "first" ? `${current.them} asked you something first. Answer theirs, then ask yours.` : "This was already answered with your link.");
  }
  if (!res.ok) throw new Error(res.message);
  lastTry = null;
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
  } }, `Tell ${them}`);
  return button;
}

const screens = {
  none() {
    show(h("h1", {}, "There is no envelope here."), h("p", { className: "dim" }, "The link may be cut short. Ask for it again."),
      h("a", { className: "button", href: "/" }, "See what Seal is"));
  },
  answer(r) {
    wax(r.them);
    document.title = `${r.them} sealed something for you`;
    show(h("h1", {}, `${r.name}, ${r.them} sealed something for you.`),
      h("p", { className: "brass" }, "Answer the same question to open it."), h("h2", {}, r.question),
      sealForm("Seal my answer", [area("Your answer", LIMITS.answer)], (text) => seal(r.n, "second", null, text)),
      h("p", { className: "dim" }, `${r.them} cannot see yours until you seal it, and you cannot change it after.`));
  },
  waiting(r) {
    wax(r.name);
    document.title = `Sealed. Waiting for ${r.them}`;
    show(h("h1", {}, "Sealed."), h("h2", {}, r.question),
      h("p", {}, `It opens for both of you the moment ${r.them} answers.`),
      nudge(r.them), getSeal(),
      h("p", { className: "dim" }, "Keep this link, or leave this page open. With Seal on your iPhone, open the link there and your phone tells you."));
  },
  async open(r, fresh) {
    wax(r.them);
    document.title = `You and ${r.them}, opened`;
    if (fresh) { show(h("h2", {}, r.question)); if (!still) await wait(700); }
    envelope.classList.add("cracked");
    if (fresh && !still) await wait(650);
    const side = (who, text, kind) => h("div", { className: `answer rise ${kind}` }, h("b", {}, who), h("p", {}, text));
    show(h("h2", {}, r.question), side(r.them, r.theirs, "theirs"), side("You", r.mine, "mine"),
      h("button", { type: "button", onclick: () => { shown = "asking"; screens.asking(r); } }, "Ask the next question"),
      getSeal(),
      h("p", { className: "dim" }, `Keep this link. ${r.them}'s next question shows up here. With Seal on your iPhone, open the link again and your phone tells you.`));
  },
  asking(r) {
    const pick = () => QUESTIONS[Math.floor(Math.random() * QUESTIONS.length)];
    const question = area("The question", LIMITS.question, { className: "short", value: pick() });
    const form = sealForm("Seal my answer", [question,
      h("button", { type: "button", className: "quiet", onclick: () => { question.querySelector("textarea").value = pick(); form.check(); } }, "Another one"),
      area("Your answer first", LIMITS.answer)], (q, text) => seal(r.n + 1, "first", trim(q, LIMITS.question), text));
    show(h("h1", {}, `Ask ${r.them}`), form, h("p", { className: "dim" }, `Sealed until ${r.them} answers too.`));
  },
};

async function refresh() {
  const before = current ? `${current.n}|${stateOf(current)}` : "";
  current = await load();
  const now = current ? `${current.n}|${stateOf(current)}` : "none";
  if (now === before || now === shown) return;
  shown = now;
  if (stateOf(current) !== "open") envelope.classList.remove("cracked");
  scrollTo(0, 0);   // the envelope is the show
  await screens[stateOf(current)](current, true);
}

async function run() {
  if (!secret) return screens.none();
  for (;;) {
    if (!document.hidden) {
      try { await refresh(); }
      catch (e) {
        if (!current) show(h("h1", {}, "Could not get your envelope."), h("p", { className: "dim" }, e instanceof TypeError ? "Check your connection. This page keeps trying." : e.message));
      }
    }
    await wait(3000);
  }
}
addEventListener("hashchange", () => location.reload());
run();
