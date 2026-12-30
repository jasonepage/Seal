# Seal: the product

**Version:** 1.0 · **Date:** 2026-09-15 · **Companions:** [RELEASE.md](RELEASE.md) · [CAPSULE.md](CAPSULE.md) · [SDS.md](SDS.md)

## 1. One paragraph

A person writes a small number of sealed envelopes, hands physical security
keys to people they trust, and sets the rule for how those envelopes open
after they are gone. An envelope holds a letter, a few photos, a voice
message, and the secrets: passwords, where the safe deposit key is, the
combination, the seed phrase, the thing they never told anybody. Nobody,
including Apple and including us, can open an envelope early. It takes a
threshold of custodians physically tapping their keys, after a long silence
from the owner, after weeks of loud warnings the owner can stop with one tap.

## 2. The story to build against

A 58 year old man writes four envelopes on a Sunday night. One to his wife
with every password and where the documents are. One each to his two kids,
letters. One to his business partner with the domain registrar login. He hands
a key to his wife, one to his brother, one to his attorney. The rule is any two
of those three, after 90 days of silence and three weeks of warnings. He spends
two hours. If he opens the app once during those three weeks, it all stops
cold.

He does this once. The custodians do nothing for years. That is why this is a
product one person can adopt, where the messenger it replaced needed pairs.

## 3. Words

| Word | Meaning |
|---|---|
| Owner | The person who writes the envelopes. One estate per identity. |
| Envelope | One letter, photos, voice message and secrets, for one recipient. |
| Recipient | Who an envelope is for. Must be a Seal identity the owner met in person. |
| Custodian | Someone the owner handed a security key to. Holds one Shamir share. |
| The rule | Silence days, warning days, grace days, M of N, pause or veto. |
| Heartbeat | One signed line the owner's phone writes on every launch: "I am here." |
| Claim | A custodian saying "I believe the owner is gone." Starts the warnings. |
| Release | M custodians have tapped; the claimant combines the shares. |
| Capsule | The archive of record: one file per custodian, outlives the company. |

## 4. What the owner does

1. Registers with a security key or a passkey, exactly as before.
2. Meets each custodian and each recipient in person and runs the two minute
   ceremony, exactly as before. That ceremony is what pins their key.
3. Writes envelopes. Each is for one person. Secrets are sealed exactly as
   written, never corrected, and shown again only after Face ID.
4. Makes people custodians, hands each a key, and records the handover with
   the existing two-sided custody receipt (their tap on the owner's phone).
5. Sets the rule. Defaults: 90 days, 21 days, 14 days, and pause.
6. Taps Seal. Everything is encrypted on the phone and published. Custodians
   and recipients are told they have a part.
7. Opens the app now and then. That is the whole ongoing obligation.

## 5. What a custodian does

Nothing, for years. Their phone quietly checks the owner's record. When the
owner has been silent past the limit it says so, signed, once a day. A
custodian may start a claim, object to one, withdraw an objection, and, once
the claim is open, tap their key. Whoever started the claim combines the
shares once enough keys are tapped. See [RELEASE.md](RELEASE.md).

## 6. What a recipient does

Nothing until the release. Then their phone finds their key table by trying
to open each one with their own key, opens their envelopes in the order the
owner chose, and shows the letter, the photos, the voice message and the
secrets, with a byte-exact copy button.

## 7. What is promised, precisely

- **Nobody outside the people the owner chose can open an envelope early.**
  At a rule of one, one key holder who rebuilt the app, together with the
  envelope's own recipient, is enough; the app says so on the rule screen
  and during onboarding. An envelope's content key sits in a
  key table under a random key that is reachable only two ways: the owner's
  devices, or the recipient's devices plus the Estate Key. The Estate Key
  is reachable only by the owner's devices or by combining M of N Shamir
  shares, each wrapped to one custodian's devices with X25519 plus ML-KEM-768.
- **Stopping is easy, starting is hard.** A heartbeat from the owner's phone
  (Face ID at most, never the hardware key) beats everything. Starting needs
  the silence, the warnings, the grace and M physical taps.
- **A custodian learns nothing about the envelopes.** Not the titles, not the
  recipients, not which exist. After release the claimant holds the Estate
  Key, which opens nothing on its own.
- **The record outlives us.** Each custodian can export a capsule; a script
  with no Seal in it checks every signature and every token.

- **Rules of another kind (1.3, section 17).** Everything above is the
  quiet rule. A break glass rule opens the moment M key holders tap
  together, on any day, and the owner cannot stop it. A right away rule
  opens for its recipient as soon as it is sealed, with no key holders.
  The owner picks the kind once, before the rule's first seal.

## 8. What is not promised, precisely

- **That the owner is dead.** Silence is silence. The warnings exist because
  a long hospital stay looks the same as death from the outside.
- **That recipients are who the owner thinks.** Seal proves credential A did
  something with credential B. Binding a credential to a passport is what
  notaries do.
- **Hiding everything.** The record shows how many recipients there are (one
  key table each), how many blobs, and that a given hash has some part in
  some estate (the invite record is addressed by hash). Titles, letters,
  secrets and who-is-who are hidden.
- **A recipient who is not a Seal identity.** Envelopes are wrapped to a
  recipient's devices, so the recipient must have registered and met the
  owner in person. Letters to a child who has no phone yet are a known gap;
  the honest options (a printed share, a "whoever opens it" envelope that
  the claimant can read) each weaken the isolation promise and were not
  built without a decision.
- **A second owner device.** The owner's working copy lives on one phone's
  keychain. A second phone signed into the same identity can read the
  published record and, holding the same identity's KEM keys, open the
  owner wraps, but it does not carry the working copy of drafts or media.
- **Undoing a release.** Once the Estate Key is published the seal is broken.
  A heartbeat after that changes nothing.

## 9. Age and plainness

Half the users are over sixty. Bigger text mode bumps every screen. Every
sentence in the app was written to be read aloud to a parent. Where the
product has to say something technical it says the plain thing first:
"Your envelopes are closed." "A custodian has started a claim. If that is not
what you want, tap the button. It stops everything."

## 10. What stays from the messenger

The identity and ceremony layer, the hybrid wrapping, the signed record with
its timestamps, custody receipts, sealed cards (now the secret fields), the
theme and Bigger text mode. Everything else was retired in commit
"Phase 7: the messenger is retired". `git log` keeps it.

## 11. The blank page, and the interview that is meant to fix it

**Built and shipped in 1.0** (`Seal/Views/Interview/`): the eleven questions
as data, the plain fallback, the on-device drafter, one follow-up, and a
dictation button on every answer. The text below is the design it was built
to. Section 13 is what comes next.

### The failure this exists for

The way this product fails is not cryptographic. It is a woman of sixty-eight
who buys it, names three custodians, hands out three keys, sets the rule, taps
Seal, and dies with an empty vault. Every ceremony worked. The release machine
ran exactly as designed. The envelopes opened, and there was nothing in them.

Writing to the people you are going to leave is the hardest writing there is,
and the app currently hands you an empty text field and a cursor. Section 4
lists what the owner does; step one of it is the step most people will never
take.

### What it is

An interview, on the phone, that asks questions and turns the answers into a
draft envelope the owner then edits. It is not a ghostwriter and it never
signs, seals or sends anything. It produces a draft in the editor, and the
owner changes every word of it if they want to.

A real run of it: she opens Seal on a Sunday. It asks who is hardest for her
to write to. She says her daughter. It asks what she has never said to her.
She talks for two minutes. It asks whether the daughter should read this
before or after her brother's. Half an hour later there are three envelopes
in the vault that would otherwise not exist.

### The promise, which is the part to decide first

**Nothing the owner writes or says leaves the phone. Not to a server, not to
Anthropic, not to Apple's private cloud.** On-device inference only. If the
model cannot run on this phone there is no model on this phone, and the
fallback below runs instead. This is not a performance choice. The whole
product is one promise about secrets, and shipping a feature that reads every
envelope and sends it anywhere would end that promise whatever the fine print
said.

### How it would be built

Apple's Foundation Models framework, which is a system framework on iOS 26
and therefore not a new dependency, runs on the phone, costs nothing, and
returns structured values rather than loose text, so an answer can come back
as a draft with a title, a recipient and a body. It touches no cryptography
and no wire format: it writes into the same editor a thumb does.

### The fallback is most of the feature

Apple Intelligence only runs on recent hardware, so a good number of the
phones this is built for cannot run any model at all. The fallback is the
same question set as plain text with no follow-ups, and it is worth saying
plainly that this gets most of the way. The questions are what unsticks
somebody. The model earns its place on the follow-up question it asks next
and on turning two minutes of rambling into a letter, not on the list.

Build the fallback first. If the question list alone does not get people
writing, a model on top of it will not either.

### What it must not do

**It does not help set the rule or pick the custodians.** The policy is four
numbers and three of them have four allowed values each. A conversation that
fills in a form is worse than a form. And the hard part of choosing custodians
was never the numbers, it is which people, which is a judgement about a family
that a small model running on a phone has no business having an opinion about.
The app already says the only true thing there: pick people who will still be
reachable in ten years.

## 12. Attach a file, and what the phone can read from it

**Not built. Written down 2026-09-16 so it is not reinvented, and so the
promise below is decided before anybody writes code. Queued behind
section 11; both ride on the same on-device model.**

### The case

Karen has a PDF of her life insurance policy, the deed to the house, and
the folder of statements the bank emails her. Today she can type a
password into a secret and a sentence into a letter. She cannot put the
policy itself in Mike's envelope, and she cannot get from a forty page
PDF to "call this number, quote this policy, the beneficiary is you"
without reading it herself on a Sunday night. Most people do not.

### What it is

A seventh card in the editor, "Files", beside photos, voice and video.
A file is sealed exactly like a photo: encrypted on the phone under the
envelope's content key, one blob, listed in the recipient's key table,
opened on their phone after the release. PDFs, images of documents, and
plain exports (a folder of text, a zip) are all just bytes to the
envelope. Nothing about the key hierarchy, the machine or the capsule
changes; `MediaItem.Kind` gains a case, and every phone must run a
current build, as with video.

On top of that, and only when the phone can run Apple's on-device model
(the same test as section 11): "Read it for me." The phone pulls the
words out of the file (PDFKit for a PDF, the text files in an export),
keeps a small index of them on the phone, and offers "what to do first"
steps drawn from the file, each pointing at the page it came from. The
owner ticks the ones that are right and edits the words. The steps go
into the envelope's existing list. The file itself is not summarised
into the letter; the letter stays hers.

A real run of it: Karen attaches the policy PDF to Mike's envelope and
taps "Read it for me." Ten seconds later: "Call MetLife on 1-800-... and
quote policy 4471 (page 2). The beneficiary is Michael Page (page 3).
Premiums are paid to March (page 7)." She keeps the first two, deletes
the third, and seals. Mike gets the steps, the PDF, and the letter, in
that order.

### The promise, decided first

**Nothing in a file leaves the phone. Not to a server, not to us, not to
Apple's private cloud.** The reading and the index happen on the phone
or they do not happen; with no model on this phone, the card still
attaches the file and offers no reading. This is section 11's promise
applied to documents, and it is the only reason a product about secrets
can offer this at all. In the first cut no index is kept at all: the
reading is done on demand, and its only output is the steps the owner
ticks, which are sealed with the envelope like every other step.

### What it is not

- **Not a digital footprint dashboard.** "Upload your TikTok export and
  see what they kept about you" is a different product for a different
  customer, and it would pull Seal back toward being two ideas in one
  app, which is the mistake the messenger was. An export can be attached
  to an envelope like any file, and read for steps like any file, and
  that is where it stops.
- **Not a search across envelopes.** The index is per file, per envelope,
  for one purpose: steps. No "ask my vault" box.
- **Not an OCR service.** A photographed document is attached as an
  image; the phone's own text recognition (Vision) may feed the reading
  when it runs on the phone, and nothing else does.

### Build order

Built the same evening it was written (2026-09-16, uncompiled): the
Files card and sealing (`MediaItem.Kind.file`, `Envelope.files`, the
system file picker, the reveal's viewer and share), and "Read it for me"
on top (`Seal/Estate/FileReading.swift`: PDFKit and plain text in,
pieces of about 3,000 characters to the on-device model, up to eight
proposed steps out, each ticked by the owner). A zip or an export folder
attaches and seals but is not read yet. Jason's call to build it now
rather than after section 11; the ordering argument above still stands
for what to show real people first.

## 13. One question a week (planned for 1.1)

**Not built. Decided 2026-10-13. Nothing here touches cryptography, the
wire format, or the release machine.**

### The failure this exists for

Section 11 fixed the blank page for people who sit down for half an hour.
Most people never sit down for half an hour. They buy Seal, run the
interview once or not at all, seal three thin envelopes, and the vault
stays thin for years. The second failure is the check-in: the owner has to
open the app for no reason, so the heartbeat feels like a chore and a
missed one feels like a false alarm waiting to happen.

One feature answers both. The app asks one question a week about one
person. Answering it is the check-in.

### What it is

Once a week, at a time the owner picks, the phone shows one notification.
The notification never names a person, an envelope or a secret, exactly
like the password reminder in `SecretReview.line`. Something like: "One
question this week. It takes a minute." Tapping it opens Seal on one
question, big, with the recipient's name, the dictation button, and skip.

- Week one is always "What do you want them to know first?" for the
  first person in the vault. The first notification teaches the owner what
  these are, and that question is the easiest to answer out loud.
- After that the question comes from the weekly letter set below, rotated
  across the people in the vault so each recipient gets a new paragraph
  every few weeks. The section 11 list has six letter questions, which
  with three recipients repeats a pair every eighteen weeks, so the weekly
  set is larger (at least twelve) and the promise is softer than "never
  twice": no person is asked the same question twice in six months, and
  "What should they do first?" is allowed back once a year on purpose,
  because that answer goes stale.
- Secret questions (logins, codes, where things are, and the money
  question below) are asked at most once per person and never by
  notification, because a notification is the wrong moment to type a
  password. They stay in the one-sitting interview, plus a yearly "still
  right?" nudge that already exists in `SecretReview`.
- The answer is drafted the same way the interview drafts: `OnDeviceDrafter`
  when the phone has a model, plain text when it does not. It is appended
  to that person's envelope as a new paragraph. The owner sees it in the
  editor before anything else happens.
- Up to two follow-ups instead of one, from the same on-device model, with
  the same twenty word cap and the same secret-word filter in
  `InterviewFollowUp.clean`. A follow-up that fails the filter is dropped
  and the week ends.
- Answering, or even opening the question and skipping it, calls
  `heartbeat()`. That is the whole check-in. The release machine sees an
  ordinary heartbeat and nothing in it changes.

### Sealing

`updateEnvelope` un-seals on any edit, and `sealAndPublish` needs only the
device key and a network publish, never a hardware key tap. The app does
not seal on its own. That keeps the section 11 promise that the helper
never signs, seals or sends anything, and it means the owner reads the
paragraph at least once.

But the tap lives in the answer flow, not on another screen. The owner
answers, sees the drafted paragraph, and the big Seal button is right
there under it. If sealing meant a separate trip to the home screen, a
year of paragraphs would die in unsealed drafts, because the release
machine only ever publishes sealed envelopes. One answer, one look, one
tap. "Not now" is allowed and the home screen then says "one envelope has
changed since you sealed"; an unsealed change is on this phone only, and
the sealed copies the custodians hold are the last ones the owner
approved.

### The promise, unchanged, and one line of copy that must change

Nothing the owner says or writes leaves the phone. The notification
carries no content. The model is Apple's on-device framework or nothing.

The one-sitting interview says "Your answers are not saved anywhere. If
you close this, they are gone and you start again"
(`InterviewQuestions.temporary`). That is false for the weekly question,
whose answer goes into the draft. The weekly screen needs its own line
that keeps the privacy half and drops the ephemeral half. Something like:
"This stays on your phone. It goes into the envelope only when you seal
it." Written once, in the questions file, next to the other.

### The weekly letter set

The six section 11 letter questions plus the eight below, fourteen in
all, each passing the file's own bar: answerable out loud, in a
sentence, by somebody who has never written a letter like this. Read
aloud and accepted 2026-10-13. With two or more recipients the six-month
promise holds; an owner with one recipient sees a repeat at week fifteen.
That edge is accepted for 1.1, and since the list is data, growing it in
a later release costs nothing.

- What is a day with them you would live again?
- What did they teach you without meaning to? (Hint: Not a lesson.
  Something you picked up just by being around them.)
- What do you worry about for them?
- What is something of yours you want them to have, and why that?
- What did you get wrong with them that you would do differently?
- What do you want them to do on a hard day?
- What are you proud of them for that you never said plainly?
- What do you want them to tell their kids about you?

### The money question

The marketing line is "life insurance for your crypto," and nothing in the
section 11 list asks about money directly. "What do they need to be able
to log into?" will not surface a seed phrase, because most people do not
think of a seed phrase as a login. One more secret question, asked in the
one-sitting interview and never by notification:

> Is there money or an account they would never find on their own?
> Hint: A wallet, a seed phrase, a safe deposit box, an account nobody
> else knows about. Saved exactly as you type it.

Target: `.secret(kind: .statement, label: "Money they would not find")`.

### What it must not do

- It does not ask about the rule or the custodians (section 11).
- It does not nag. One notification a week, one reminder if it was missed,
  then silence until next week. Missing a question is not a missed
  heartbeat; the heartbeat still fires on every launch as it does today.
- It does not ask two people's questions in one sitting unless the owner
  asks for more ("Another one?" at the end, never pushed).
- It does not run for a released set.

### A real run of it

She seals three envelopes in October. Every Tuesday at eight her phone
says there is one question. Some weeks she talks for two minutes about her
daughter while the coffee brews; some weeks she skips. By Christmas each
envelope has eight or ten paragraphs that did not exist in October, her
custodians have seen a heartbeat every week, and she has never once opened
Seal "to check in."

### Build order

1. The scheduler and the one notification, copied from `SecretReview`.
2. Rotation: which person, which question, stored per owner like
   `SecretReview` settings, wiped by `EstateStore.wipe`.
3. The single-question screen, reusing the section 11 question view.
4. Append to the envelope through `updateEnvelope`; the home screen's
   "changed since you sealed" line.
5. Two follow-ups.
6. Tests: week one is always "know first"; rotation never repeats a
   letter question for the same person within six months; secret
   questions never come by notification; a skipped week leaves no trace;
   opening the question calls `heartbeat()` once whether answered or
   skipped; the Seal button on the answer screen seals exactly the
   changed envelope.

Ship 1.1 with the new icon from `docs/icon.png`.

## 14. Adding a key holder in one go (planned for 1.1)

**Not built. Decided 2026-10-14.**

### The failure this exists for

The setup card's second step says: open People, add them, then make them
a key holder. That is two tabs and three screens, with another person
standing there the whole time, and the card describes the work instead of
doing it. It is the step people ask about, and it is the step that gets
left half done: a person added under People who never becomes a key
holder, or a key holder whose handover was never recorded.

### What it is

One flow, from the setup card and from the Keys tab, called "Add a key
holder." It runs the ceremony that already exists, in order, with nothing
else on the screen:

1. Who. People already met who are not key holders yet, as rows. Or
   "Someone new": the scanner, then the existing verify step (they tap
   their key on this phone), then the matching phrase.
2. "Make Karen a key holder?" One tap. `addCustodian`.
3. The handover, right there: "Karen confirms on this phone." The same
   two-sided receipt `PersonView` records today. It can be skipped and
   recorded later from her person screen, and the card says so.
4. Done. "Karen holds a key." The printed page is offered once, with a
   line saying it is also on her person screen.

Back on the card, the step is checked. Nothing underneath changes:
`forgeFriendship`, `addCustodian`, `ReceiptService.issue`, the same
records, the same signatures. The flow is a different order of the same
screens with the tab hopping removed.

### The walkthrough before sign up

Fifteen cards before a person has typed their name is a wall. Before sign
up the walkthrough is three cards: what Seal is, which one are you, and
what you do tonight. Every other card still exists and opens from "How it
works" on the home screen, where it was already reachable as "Watch it
happen." Nothing is deleted.

### What it must not do

- It does not invent a shorter ceremony. The scan, the tap on this phone
  and the spoken phrase are the whole reason a key can be trusted.
- It does not pick the rule. Step three of the card still does that.
- It does not run in demo mode, where there is no ceremony to run.

## 15. Seal in a browser (planned for 1.2)

**Not built. Decided 2026-10-14. Scoped here so 1.2 starts from a page
and not from a conversation.**

### The failure this exists for

The daughter has an Android. The brother does not want to install
anything. A key holder gets a new phone and cannot be bothered. Today
every one of them needs an iPhone with Seal on it, or the owner's
envelopes are stuck. The owner is the only person who should ever need
the app.

### What it is

A page on sealmessenger.com where a key holder or a recipient signs in
with the same security key or passkey (the relying party is already this
domain), and does their part from any browser:

- A recipient, after a release: opens their envelopes and reads them.
- A key holder: sees that someone trusts them, confirms they still have
  the key, starts or objects to a claim, taps their key, combines.

The owner still writes and seals on the iPhone. Nothing here lets a
browser write envelopes.

### Why it is possible

- Every record is in the CloudKit **public** database. A browser reads
  them through CloudKit JS with the container's web token. No Apple ID.
- A browser is one more device. The iPhone already handles a new phone
  by making a fresh device key and having the root key endorse it with
  one tap. The page does the same.
- The arithmetic is standard: P-256 (the key tap), X25519, AES-GCM, HKDF
  and SHA-256 are built into every browser. ML-KEM-768 is the one piece
  that needs a library. The PRF trick for sponsored keys works in Chrome
  and Safari.

### The one thing that changes a promise

CloudKit JS does not let an anonymous browser write to the public
database. So a claim, an objection, a tap or a custody confirmation from
the web goes through a small relay on the Cloudflare Worker that already
serves the site, using a server-to-server key. The relay cannot forge
anything: every record is signed by the person's own key in the browser
before it is sent, and every phone checks the signature and not the
sender. But it is a server of ours in the path for writes.

The site today says "there is no Seal server." For 1.2 that becomes
"nothing we run can read, open or change your envelopes," which is still
true and is the promise that matters. Decide this before writing code,
not after.

### Build order

**1.2a, the recipient page (most of the value, a fraction of the work).**
Sign in with the key, find the key table by trying to open each with the
device key, decrypt and show the letter, the photos, the voice note and
the secrets with the byte-exact copy button. Read only. No relay needed,
because reading is anonymous. Ships on its own.

**1.2b, the key holder page.** The device endorsement, custody
confirmation, claim, objection, tap, combine, through the relay. This is
the Swift estate log, the release machine and the Shamir code written
again in JavaScript, and it has to match byte for byte or the phones
will refuse what the browser writes.

**Test vectors first.** Before any page, export the fixtures the Swift
self-tests already use (record encodings, digests, shares, a full
release log) to JSON, and make the JavaScript pass the same checks. That
is what "matches byte for byte" means, and it is the only way a second
implementation of this protocol is safe to ship.

### What it must not do

- No writing envelopes from the web. Owners use the iPhone.
- No account, no email, no password. The key is the sign-in.
- No relay that can read: the relay sees signed ciphertext and nothing
  else, and the page says so.

### Decided 2026-10-16

- **The write path is the relay.** Key holders on the web write through
  the small relay on the Cloudflare Worker. The site's line becomes
  "Nothing we run can read, open or change your envelopes," and it is
  never printed alone. It always comes with two plain sentences: the web
  page is code we serve, so a takeover of the site could change it (the
  iPhone app and the capsule never depend on the site); and the relay can
  fail to deliver a record but cannot forge one, so the page checks
  Apple's copy before it says anything was saved.
- **1.2a starts with sponsored keys, web only.** No App Store release for
  it. Everyone else comes with the owner side change below, in the 1.2 app.
- **The copy changes ship with 1.2a, not before.** Drafted, stage by
  stage, in docs/WEB_COPY_1.2.md.
- **Test vectors before any page.** Set 1 is written (below).
- **How the browser dates events (decided 2026-10-17).** The phone keeps
  FirstSeen, the moment it first held each event, so a key holder cannot
  backdate a claim, a tap, a release, an objection or a withdrawal. A
  browser keeps nothing, and timestamp tokens alone do not cover it:
  objections and withdrawals are never stamped (`EstateEngine.publish`),
  and stamping runs in the background and can fail. So for those five
  kinds the browser uses the verified token time, or the actor's own
  time when there is none, and never earlier than the CloudKit record's
  modification time. Apple's server sets that time, nobody's phone does.
  Modification, not creation: a record made empty early and filled in
  later with a backdated event would carry an early creation time. Only
  the record's author can change it, and attaching a token is the only
  normal change, so the worst it does is date an event a little later,
  which can delay a release and never open one early. Every other kind
  keeps the token-or-claimed rule, as on the phone. To check while
  building: that CloudKit Web Services returns `modified.timestamp` on an
  anonymous read of the public database.

### What reading the code on 2026-10-16 changed in this plan

1. **A browser opens only what was wrapped to it.** A table's
   `releaseWraps` and a key holder's share are wrapped to the devices that
   were endorsed when the owner last sealed (EstateKeys.swift). "A browser
   is one more device" is true, but a device endorsed after the owner is
   gone opens nothing. Sponsored virtual devices are already wrapped to,
   which is why 1.2a starts there. For everyone else the owner's phone has
   to notice a newly endorsed device of a recipient or key holder and wrap
   to it while the owner is alive: new release wraps for that recipient's
   table, and a new epoch for a key holder's share (cheap, see ROTATION in
   EstateKeys.swift). That is an iPhone change and goes in the 1.2 app.
   **Built 2026-10-17, compiled and on TestFlight the same day.** Recipients: every heartbeat
   rewraps a table whose recipient's verified devices differ from
   `Estate.publishedRecipientDevices`, at the same epoch, in the
   background (`EstateEngine.coverNewRecipientDevices`). Key holders: the
   detection already existed (`custodiansWithNewPhones`, and the seal
   rotates for it); a seal also publishes drafts, so it stays the owner's
   tap, now with a notification (`OwnerNotices.postNewKeyHolderDevices`).
2. **The browser device is a PRF virtual device, like a sponsored key.**
   The page makes the device halves, locks them under the security key's
   PRF secret, publishes the locked blob and has the root key endorse it.
   Nothing goes in browser storage: the halves are unlocked into memory
   while the tab is open and are gone when it closes. This is the only
   version that agrees with the objections page, which says key material
   in browser storage can be read by a bad script and is lost when someone
   clears their data, and it makes the device work in any browser the
   person signs in on. It needs a key that does PRF. A hardware key
   (YubiKey 5) does in Chrome, Edge, Firefox and Safari. An iCloud Keychain
   passkey only exists on Apple devices, so on Android it means a hardware
   key. (Decided 2026-10-16.)
3. **The page itself is the larger trust change, and it starts at 1.2a.**
   The site serves the code that holds the opened letter. Limits on that:
   a strict Content Security Policy in site/_headers (scripts from this
   site only, connections only to CloudKit and the relay), no third party
   scripts, the two libraries vendored into site/ and pinned with
   subresource integrity hashes, and the hashes of every file the page
   serves published in the repo so anyone can compare. That narrows the
   trust; it does not remove it, and the copy says so.
4. **The relay can drop.** It cannot read or forge, but it can lose a
   record, and losing an objection matters. The page reads the record back
   from the public database before it says "saved", and the iPhone path
   stays open. Unknown: records written with a server to server key belong
   to that key's identity, and under CloudKit's default roles a creator
   can change or delete its own records. Check the security roles in the
   CloudKit Console before 1.2b. If the relay key can delete what it
   wrote, the page should say that too.
5. **The release judgment has to come along, even for reading.** The page
   must not open an estate just because a published key matches the
   owner's commitment (rule 1 in ReleaseFeed.swift). The phone honors a
   release only when rules 2 and 3 also hold (AUDIT C1), or one key holder
   running their own code could release early and the browser would be
   the easy way around the check. So 1.2a ports ReleaseFeed,
   ReleaseMachine and the event signature checks too. Open question: the
   phone dates events by when it first saw them (FirstSeen), and a browser
   with no storage has no such memory. The RFC 3161 timestamps on the
   countdown events are the likely answer. Decide before porting.
6. **Epochs in JSON.** RecipientTableWrap carries `epoch` as a JSON
   number. JavaScript is exact only up to 2^53. Real epochs are small, but
   the page parses them as strings.
7. **"No third party code" stays true for the app only.** The page needs
   one library for ML-KEM-768 (@noble/post-quantum), and one for P-256
   (@noble/curves) unless signing can be done with WebCrypto alone. The
   README row splits into app and web.

### Vectors, set 1 (written 2026-10-16, passing on a Mac 2026-10-17: 34 checks)

`tools/vectors/main.swift`, run by `sh tools/export_vectors.sh`, compiles
the app's own KEMBundle, Shamir, EstateKeys and SponsoredKey source and
writes docs/vectors/web-set1.json: the AAD strings, ML-KEM-768 from a seed,
bundle parsing, hybrid wraps in both suites, a sponsored key's locked
blob, and a small estate (three key holders, two of three rebuild the
key, one table that is the sponsored recipient's and one that is not, and
one content blob). It needs macOS 26 or later for ML-KEM-768.

`tools/vectors/check.mjs` opens all of it with WebCrypto plus the two
libraries, using functions written to move into the page unchanged:

    cd tools/vectors && npm install
    node check.mjs ../../docs/vectors/web-set1.json

First run against the real Swift output on 2026-10-17: 34 checks, 0
failures, using the page's own crypto code (`site/open/js/crypto.js`).
Before that, the checker was tested against a stand-in file made by separate Python
code (31 checks pass, and a flipped byte in a blob and a wrong ML-KEM
secret both fail). It has not yet met the Swift output. If the first Mac
run fails, the likely places are the ML-KEM seed format (the checker
expects CryptoKit's seed to be the 64 byte FIPS 203 seed) and
SponsoredKey.swift needing `import Security` to compile on its own.

### 1.2a as built (2026-10-17, not live)

`site/open/`, tests in `tools/webtests/` (`sh tools/webtests/run.sh`).
What the page does, in the phone's order: two taps of the security key
(the first with every verified-tier credential id in the directory, the
second asking that key for its PRF secret over the sponsored device's
salt), unlock the sponsored halves, check they match the endorsed bundle,
open the estate invites, then for each estate fetch the record, admit
only what endorsed devices signed (owner first, key holders pinned to the
owner's epoch statement), judge the release, and open tables only after a
release judged earned whose key matches the owner's commitment.

Things a reviewer should know:

- **The owner's key is trusted on first sight, every visit.** The phone
  pins it; a browser keeps nothing. That is the same trust a sponsored
  recipient's phone has on its first sign-in. The page shows the writer's
  three words so a reader who knows them can compare. A forged estate
  needs a forged owner identity, signed events and a forged invite, and
  the words would differ.
- **Copying a secret** goes through the browser clipboard, which a page
  cannot limit to the device or clear later. The page says so.
- **Checked on 2026-10-17 against Production:** the API token answers
  only when the request names https://sealmessenger.com; an anonymous
  public read does return `modified.timestamp`; and the page's identity
  checks accept 23 of 23 real device endorsements in the directory
  (`node tools/vectors/live-check.mjs <token>`).
- **A real key in a real browser, 2026-10-17:** a YubiKey registered as a
  sponsored key on the TestFlight build signed in on the live page in
  Firefox on a Mac: both taps, the PRF secret, the unlock, and the
  unlocked bundle matching the endorsement. So the key gives the browser
  the same secret it gave the iPhone. Two fixes found on the way: a
  script named fingerprint.js is blocked by privacy filters, and a JSON
  content type makes CloudKit fail every browser request (preflight).
- **Unknowns to settle before it goes live:** that asset
  downloads from `*.icloud-content.com` allow a browser to fetch them; and
  that one security key gives the same PRF secret to Chrome, Safari and
  iOS (the "must be tried on real hardware" item below).

### 1.2b as built (2026-10-17, live the same night)

First real entry through the relay, 2026-10-17: a sponsored key holder
confirmed custody from Firefox on a Mac, the relay's server key was
accepted by CloudKit, and the page read the saved entry back. Three
fixes on the way: an unbound `fetch` in the Worker, no `atomic` on a
public default zone save, and the key holder role lost when a person is
also a recipient (see the 1.2 changelog).

Key holders with a security key registered for them can do their part
on the same page: confirm they still have their key, start a claim,
object or withdraw an objection, tap, and, as the claimant, combine.
Each is a port of the EstateEngine function of the same name, with the
same guards (ReleaseMachine, now in release.js), signed by the sponsored
virtual device's own P-256 key (signer.js), so every phone admits it as
an entry from an endorsed device of that key holder. Code:
`site/open/js/keyholder.js`, `signer.js`, and the relay in `worker/`.

The relay (`POST /relay/event` on the same Worker as the site):
same-origin only; refuses anything but a key holder's kind of entry,
anything whose signature does not check out, and anything not signed by
a device the actor's own root key endorsed; for claims, taps and
releases, asks FreeTSA for a token and attaches it only if it verifies
under the pinned certificate; then creates the record with the
server-to-server key, never replacing one. The page then reads Apple's
copy back and says "saved" only when it is the entry it signed.

Found on 2026-10-17 in the CloudKit Console: `_creator` has Write on
every record type, so the relay key can change or delete what it
created. Changing breaks the signature, so the phones drop it; deleting
is the real power, above all over an objection. The site says so.
Taking Write away from `_creator` would break the phones, which update
their own records.

Not in 1.2b: making a new browser device for someone who uses the app
(item 2 above). Only sponsored keys work on the web, for both roles.
Tests: `tools/webtests/keyholder.test.mjs` (custody, claim refused early
then accepted, objection and withdrawal, taps refused during warnings and
twice, release refused for a non-claimant, the combine, the recipient
opening, the relay refusing five ways, server-to-server signing).

### Vectors, set 2 (not written)

Event body encoding and the bytes each event signs (EstateLog), the
endorsement commitment and WebAuthn assertion checks (IdentityManager,
WebAuthnParsing), the release judgment (ReleaseFeed, ReleaseMachine), and
the real envelope payload with its photos, voice note and secrets
(Envelope.Payload, MediaItem, SealedCard). Each needs its file to compile
without the app around it first.

### Must be tried on real hardware

The PRF secret. One hardware key, one salt: unlock the same sponsored
blob on an iPhone and in Chrome on Android and on a computer. WebAuthn
hashes the salt the same way everywhere, so the secret should match, but
nobody has watched it happen and no vector can prove it.

## 16. Easier for everyone (planned for 1.3)

Built 2026-11-02 and 2026-11-03, not compiled yet. Six small things, each aimed at the
person over sixty this app is written for.

### The failure this exists for

Nothing in 1.2 is broken for somebody who is good with phones. The gaps are
for everybody else: a technical word on a screen that has to be read
aloud, a check-in reminder that only says "open the app", a letter in small
type for somebody who cannot read small type any more, and a preview of
what the family will see that sat in a menu most people never open.

### What it is

1. **Plain words.** "Revoke device" became "Remove device", "Delete
   identity" became "Delete my account", key shares became key pieces, and
   every line a person reads says "account" where it said "identity". The
   promises in section 7 did not change; only how they are said.
2. **Harbor's one next step.** On the quiet home screen, once everything
   is sealed, Harbor holds one line: the single most useful thing left. A
   key handover nobody recorded, then a key holder whose key check is
   overdue (only when the owner turned key checks on), then a backup key. Nothing while something is unsealed, because
   the strip and the Seal bar already say that. Harbor stays off key,
   identity and release decision screens; this card is on the home screen
   and opens them.
3. **Read it to me.** Under an opened letter. The phone's own voice, on
   the phone, reads the title and the letter. Never the secrets. It stops
   on a page change, on close, and the moment the app leaves the
   foreground.
4. **"I'm still here" on the reminder.** The button opens the app, the
   same as Siri and the widget (CheckInIntent.swift). It never writes in the
   background, because the check-in is signed by a key that works only on
   an unlocked phone, and it never goes around the app lock.
5. **The preview in plain sight.** "See what your family sees" under the
   envelope list and on the sealed confirmation.

6. **The owner is really warned during a claim** (added 2026-11-03).
   Key holders are told the owner "is warned every day". Before 1.3 the
   owner's phone said nothing after the quiet period ended. Now a refresh
   that finds a live claim says so at once and schedules a line a day
   until keys can be tapped, and the week after the quiet period ends has
   a line a day of its own, so a missed push cannot make a claim silent.
   And a background wake never checks in: only a person opening the app
   does, which is what section 7 and CheckInIntent.swift always said.

### What it must not do

- Check the owner in from a background wake.
- Read a secret out loud.
- Sign a check-in from the lock screen or in the background.
- Put Harbor on a screen where somebody is deciding about a key or a
  release.

### Left for later

- A practice run for key holders (a pretend release), so the first time is
  not the real day. It must not teach anything the real one does not do.
- Spanish. Crypto, estate and recovery words need a careful human review.

## 17. When a rule opens: quiet, break glass, right away (added to 1.3, 2026-11-03)

**Built 2026-11-03, not compiled yet. Decided the same day: it ships in 1.3,
a right away rule needs no key holders, right away rules seal for free, and
break glass is instant (Jason chose it over a short wait the owner could
refuse).**

### The failure this exists for

Nobody can demo dying. At a table, at a talk, or with a planner showing a
client, the only Seal moment anyone could see was a sealed envelope that
does nothing for years. And two real needs did not fit a 30 day minimum: a
family or a business that needs a password in an emergency while the owner
is alive but cannot be reached, and a reporter or a traveler who needs a
short fuse.

### What it is

One rule is one box of keys (RuleBook.swift), so the choice belongs to the
rule, never to a single envelope. The rule screen has a new first question,
**When it opens**, with three answers. It is chosen once, before the rule's
first seal; after that the owner makes a new rule for another kind (at most
three rules, as before).

1. **When I go quiet.** The rule as it always was. The silence choices are
   now 7, 14, 30, 90, 180 and 365 days. Under 30 the rule screen says that a
   hospital stay or a lost phone can start a claim too. A new second rule
   still starts at 30.
2. **Break glass.** Instant. No silence, no warnings, no grace. Any key
   holder may start a claim on any day, it is open for taps at once, and it
   opens the moment M keys are tapped. Nothing the owner does stops it: not
   a check-in, not the cancel button, which break glass does not show. The
   owner is told when a claim starts. Real case: the family's crypto
   recovery words, or a company's master passwords. No one sibling or
   employee can open it; any two together can, the same minute.
3. **Right away.** A message in a bottle. No key holders and no release.
   The moment it is sealed, its recipient opens it on their iPhone or at
   sealmessenger.com/open with their own key or passkey. Real case: a house
   sitter's key that opens the alarm code and the Wi-Fi, or a kit handed
   over at a table that opens a letter in front of the person.

The recipient of a right away envelope is still somebody the owner set up:
a Seal account met in person, or a sponsored key from a kit. It is not a
public link.

### The promise, and the lines that change

Section 7 holds for a quiet rule word for word. For the two new kinds:

- Right away: "Right away means the person holding this key can open it as
  soon as you seal it." The editor shows that line. A key holder still
  learns nothing, because a right away rule has none.
- Break glass: "stopping is easy, starting is hard" does not hold. Starting
  is hard only in people: M physical keys. There is no stopping, by the
  owner's choice. Another key holder's veto, when the rule is set to veto,
  still counts. Section 7 says so for this kind.

Not promised: anonymity. The envelope is encrypted and needs no account,
but the owner's phone writes it through their iCloud account, and Apple and
Cloudflare see network addresses like any app or site. Seal must not be
described as an anonymous tip line.

### How it is built

- `ReleasePolicy.kind`: `quiet`, `breakGlass` or `rightAway`. Missing means
  quiet, and a quiet rule encodes with no `kind` key, so every rule sealed
  before 1.3, and every older phone reading it, is byte for byte unchanged.
  An unknown kind fails the body on the phone and on the page alike.
- Break glass is the release machine with silence, warnings and grace all
  zero, and one change, made the same in ReleaseMachine.voidReason and
  release.js voidReason: for this kind, a heartbeat or a cancellation after
  the claim does not void it, and no claim opens too early. A key holder's
  veto still does. `ownerCanCancel` is false for it, so a check-in never
  posts a cancellation. The machine reads a resting break glass rule as
  overdue from the day it is sealed, so the screens show it through
  `ReleasePolicy.Kind.shown` (and `shown` in release.js) as all quiet, key
  holders post no daily silence observations, the owner gets no check-in
  reminders, and the claim line to the owner says it cannot be stopped.
- Right away tables: `RecipientTableWrap.directWraps`, the Table Key wrapped
  straight to the recipient's devices (hybrid X25519 plus ML-KEM-768), AAD
  purpose `tablekey.direct.<tableID>`, epoch 0, and empty `releaseWraps`.
  The owner wraps and the table ciphertext are the same as any table.
- Sealing a right away rule skips the epoch and the key holder check; no
  Estate Key exists. `epochPublished` is set by the first seal and then only
  means "sealed". A new device for the recipient re-wraps only the direct
  wraps, the same way release wraps are re-wrapped.
- Opening, on the phone and the page, needs both: the owner's own signed
  rule says right away, AND the table is a direct one listed in the owner's
  vault. A direct table under a quiet rule is never opened, and a release
  table under a right away rule is never opened the direct way.
- Money: a seal that only has right away rules waiting skips the paywall.
  The $29.99 unlock stays on the rules with key holders.

### Tests

- Swift: `estatekeys.rightAway` (opens for its recipient alone, not for a
  stranger, not in another estate or under another table id, a quiet table
  never opens directly and has no `directWraps` key, a new device is
  covered without touching the table) and `release.policy` (7 and 14 days,
  break glass shape and round trip, open for taps at once, two taps earn
  the release the same minute, one does not, the owner's check-in and
  cancel do not void it while a quiet rule's still do, the shown states). Both run on every DEBUG launch; the
  second also in `tools/run_core_tests.sh`.
- Web: `tools/webtests/bottle.test.mjs` (23 checks), in `run.sh`.
- Vectors: `tools/vectors/main.swift` now exports a right away table and
  `check.mjs` opens it byte for byte when present. **Run
  `sh tools/export_vectors.sh` on a Mac and commit the new set**, so the
  check covers it.

### What it must not do

- Change the kind of a rule after its first seal.
- Open a quiet envelope without the full release, or a right away envelope
  for anybody but its recipient.
- Call itself anonymous.
- Post a daily silence observation or a check-in reminder for a rule that
  has no silence.

### Left for later

- Website copy. The site still describes only the quiet rule.
- A right away rule shows its owner the usual home card; a home line made
  for bottles ("sent to Ana, opens now") would be clearer.
- Mixed versions. A key holder or recipient on 1.2 does not know break
  glass: their phone reads it as overdue every day, and it still lets an
  owner's check-in void a claim, so it refuses to tap or open what 1.3
  phones accept. That fails closed, but it splits the group. Everyone on a
  break glass rule needs 1.3, and the rule screen should say so before it
  ships.
- A break glass claim never expires. One left half done stays open for
  taps until enough keys arrive.

## 18. Pass a key on (web, added 2026-11-05, safety pass the same day)

**Built on the web page only. Nothing in the app, the release rules, the
record, the relay or the capsule changed.**

### The model

One physical key carries one live letter relationship at a time. The key
holds sponsored identity A; A opens its right away letter; the holder
saves what they want; A is retired; the same key is set up on an iPhone as
sponsored identity B for the next person; a writer seals a new right away
letter to B. The old envelope is never resealed (a released set never
seals again). The writer uses their own Seal account. The traveling key is
always the next recipient's key, never the writer's.

### The rule

A key may be cleared only when the identity on it has no unfinished
obligations, and the page can prove it. Anything it cannot prove refuses
(`passOnPlan` in `site/open/js/passon.js`). In order:

1. **The current set** is a right away set, released, not cancelled, with
   no problem, and its envelopes opened.
2. **It owns nothing.** The web cannot list an identity's own sets: the app
   keeps that list in the owner's private iCloud database (OwnedSets.swift),
   EstateEvent is queryable only by `estate` (CLOUDKIT_DEPLOY.md), and
   invites name recipients and key holders, never owners. So the page proves
   it the other way: the record's raw device list, revoked devices included,
   is exactly one device, the sponsored one on this key, and there are no
   backup keys (`ownerProven`). Owner entries are signed only by a phone's
   Secure Enclave key (`EstateEventBuilder.make`), the relay refuses owner
   kinds (worker/index.js), and every phone an identity signs in on is added
   to that same list (`SyncEngine.publishIdentity`). A key that ever signed
   in on a phone is refused: "Check it in the Seal app before it can be
   cleared." A modified client that signed owner entries with the sponsored
   device's own key is outside this proof; it could only hurt itself.
3. **Every invite is accounted for.** Every set named by an invite record
   addressed to this identity (`estinv.<hash>.<set>`, read raw) must be one
   the page opened. One it could not open, or junk a stranger wrote, refuses.
   A list that hits the query's page limit refuses.
4. **Nothing is held.** No envelope in the current set is still closed by
   its "open on a date" (`isHeld`, the page's own test). Clearing would lose
   it, so the page says to come back after that day.
5. **No other obligation.** A key holder role in any set not yet released
   refuses. A recipient role in any other set that is not cancelled refuses:
   the page cannot know whether that letter was read or saved, because
   opening is local and leaves no record. A cancelled set is finished.

### The saved file

Titles, letters and "what to do first" steps (`letterFile`). Never the
secrets. Never an envelope that is still held, not even its title: the file
must not open early what the page keeps closed.

### Honest limits

- **Retiring is a directory marker, not a wiped key.** After it, every phone
  and the page refuse identity A, and Seal will not open the old letter
  with this key. But the old credential still lives on the physical key and
  its locked halves are still public. Someone with modified software and the
  key could still unlock the old letter. The copy says "Seal will not open
  your letter with this key again", not "nobody can".
- **CloudKit can lag.** The retire marker is read back by name before the
  page says anything, but the iPhone's directory query can see the old
  credential for a short while. The page says: if setup says the key is in
  use, wait a minute and try again.
- **Writing still needs an iPhone.** An Android holder can open and clear,
  not write. Count how often that stops someone.
- **The previous writer's phone** will show identity A as gone (GoneCheck).
  Expected.

### Re-registration, checked in code

Web retire writes a signed `tomb.<hash>` marker (worker/index.js
`relayRetire`). The iPhone's `fetchAllCredentialIDs` drops identities whose
marker verifies (`BackupDirectory.scanDirectory`), so `registerSponsoredKey`
no longer excludes the old credential and the key makes a fresh
non-discoverable credential (`residentKeyPreference = .discouraged`). The
page's `credentialIDs` leaves the retired identity out and offers the new
one.

### Tests

`tools/webtests/passon.test.mjs`: the held boundary, held envelopes and
secrets kept out of the file, the ownership proof, every refusal, and every
unknown failing closed. Not yet tried with a real key end to end.

## 19. One button: write a secret letter (planned for 1.4, 2026-11-24)

**Plan only. No code yet. Agreed by Jason and Vega on 2026-11-24: bottles
stay free, and this plan comes before any code.**

### The failure this exists for

Seal needs a pamphlet to understand. It should need only its name. A new
person in 1.3 meets "Which one are you?" with four roles before writing a
word, then key holders, break glass, quiet rules, silence days, warning
periods, thresholds and "start a new set". Real 1.3 line from the home
screen: "When you meet them in person and add them, it becomes theirs and
can be sealed." That is the opposite of a message in a bottle.

### What 1.4 is

For a new person, the whole app is one loop:

1. **Open.** The Seal mark and one button: "Write a secret letter." Under
   it, small: "Got a key? Open your letter."
2. **Write.** "Who is it for?" Type a name. Write a few lines. Photo or
   voice if they want.
3. **Seal.** The wax stamp comes down with an animation, a haptic thunk
   and a sound. This is the screen people will record. Spend the polish
   here.
4. **Give.** "Plug in the key you are giving Sam." Two taps on the key.
   Done. No key yet? "Get a key" opens sealmessenger.com/give.
5. **Open and pass on.** Sam plugs the key into any phone or computer at
   sealmessenger.com/open, or into the app. After it opens: "Pass this key
   on."

Nothing else shows until the person asks for it.

### What was checked in the code (2026-11-24)

1. **Money already matches /give.** `runSeal` in EstateHomeView skips the
   paywall when every rule waiting to seal is right away (`onlyBottles`).
   /give says letters that open right away are free and $29.99 unlocks key
   holders. They agree. Every bottle is free, not only the first. No
   paywall change.
2. **The write side works, with one name step.** A bottle's recipient
   must be a person record: a Seal account met in person, or a sponsored
   key (`registerSponsoredKey(displayName:)` in
   CeremonyManager+Sponsored.swift, two taps: register, then endorse and
   lock). Step 4 reuses the name typed in step 2, so the person never sees
   a second name screen. Today this flow lives in SponsoredKeyView and is
   reached only from People and from Add key holder. 1.4 moves it into
   step 4.
3. **A new owner's first rule is break glass** (EstateEngine.swift, the
   `shaped(as: .breakGlass)` line, from the 2026-11-04 decision). Break
   glass needs key holders and the $29.99 unlock, so a new person's very
   first seal runs into a key holder step and a paywall. **1.4 makes the
   first rule right away.** This reverses the 2026-11-04 decision. Break
   glass moves under More ways to seal.
4. **The pass on loop is built on the web only** (section 18) and has not
   been tried with a real key end to end. Writing the next letter still
   needs an iPhone and the person's own Seal account. The reply chain
   (each holder adds to one growing letter, resealed by someone who is not
   the owner) is not built.

### The chain: out of 1.4

Step 5 is the section 18 "Pass this key on" card, not a reply chain. The
reply chain is a later version. 1.4 adds only:

- In the app, after a bottle opens, a card that sends the person to
  sealmessenger.com/open to pass the key on (today only the web shows it).
- One real end to end test with a kit key: open, save, clear, set up as the
  next person, seal a new bottle, open it. Before anything ships.

### What moves behind "More ways to seal"

Break glass, When I go quiet, key holders, couples, check-ins, the weekly
question, family preview and How it works. Nothing is deleted. The four
role picker goes away; a person who was handed a key uses "Got a key? Open
your letter" on the first screen.

### Words that leave the main path

key holder, break glass, rule, quiet, silence, warning, threshold, estate,
set, passkey, PRF. Say "key", not "security key". Say "letter", not
"envelope". These words may still appear under More ways to seal.

### Apple

Kits are physical goods, so they are sold on the website and never through
in-app purchase (Guideline 3.1.3(e)). The "Get a key" button links to
/give. The key is pitched as how your friend opens the letter, not as a
ticket to use the app. The $29.99 unlock stays an in-app purchase.

### Website redo, modeled on getpawl.com

What getpawl.com does: a small label, a five word headline that says what
you do ("Block the app. Hide the key."), one line, two buttons, mascot art;
"Three steps." with one picture and one line each; one real App Store
review; "Plain facts." questions; the same top nav on every page.

What sealmessenger.com does today: the home page is already short, but it
has no top nav, and /get opens with three rule cards (Right away, Break
glass, If I go quiet) before the kits.

The redo:

- **Same top nav on every page:** How it works, Get a kit, Give one, Open a
  letter, Get the app.
- **Home:** headline "Write a secret letter." Line: "Seal it. Hand them the
  key. Only they can open it." Buttons: Get Seal free, Got a key? Open your
  letter.
- **"Three steps."** Write it. Seal it. Hand them the key. One picture and
  one line each.
- **One real review** once Seal has one on the App Store. None is made up.
- **"Plain facts."** What if they lose the key? Can Seal read my letter? Do
  they need an iPhone? What does it cost? Shipping and returns.
- **/get:** "Pick a kit." then "Which iPhone do they have?" with a model
  picker like Pawl's, then plain facts. The three rule cards move to How it
  works.
- **Palette stays Seal's** (warm paper, dark ink, brass, serif headlines,
  decided 2026-11-20). Copy Pawl's layout, not its colors.
- **Seal stays separate** from every other app on the site (2026-11-05
  rule). Pawl is a layout reference only and is never named.

### Unknowns

- Whether kit keys ship with a PIN already set. SponsoredKeyView tells the
  writer to set a PIN first. If kits come without one, step 4 gains a PIN
  step.
- Whether pass on works with a real key end to end.
- Whether 1.3, now in review, is approved with its link to /give.

### Order of work

1. End to end pass on test with a real kit key.
2. App: first rule right away; the one button first screen; the sponsored
   key flow moved into step 4; the stamp moment; More ways to seal.
3. Website redo.
4. Store screenshots and store text last.

---

## 20. The Swap (built 2026-12-29, not on a phone yet)

Envelopes are for once in a while. The Swap is the reason to open Seal
today. One question, two sealed answers, one reveal.

### Rules

- Both people get the same question. Neither can read the other's answer
  until both have sealed. An answer cannot be changed.
- When both are in, the wax cracks on both phones. A phone looking at the
  swap asks every 3 seconds, so "the same time" means within about 3 seconds.
- Then either person asks the next question, from the bank or their own, by
  answering it first. If both ask at once, the first to land wins and the
  other is told to answer it.
- An answer is words, a photo, or a voice note of up to 30 seconds.
- The app opens on Swaps. All it asks for is a first name, and a person who
  arrives by link is not asked even that: the envelope already has it. The
  account and the key belong to the Vault tab and are asked for only there.
- An envelope waiting on you is on the home screen, and on the widget, with
  their name.
- A reveal is never skipped or taken away. If they ask the next question
  first, the one you have not seen still comes first, and the one you are
  reading stays until you move on.
- The count of swaps opened only goes up. No streaks, nothing lost by
  missing a day.
- No thread, no reactions, no replies. Seal is not a chat app.
- "Keep this one" puts it in the kept swaps on this phone. From there "Lock
  it in your vault" makes a letter to that person, an ordinary envelope: the
  physical key and the $29.99 unlock work as before.
- Swapping is free.

### How it works

- The pair shares one 32 byte secret. It travels in the link after the #,
  which browsers do not send, or signed and encrypted to a friend's phone.
- Names, questions and answers are encrypted with keys made from it. Record
  names look random without it.
- "Both or neither" needs something neither person controls. Half of each
  answer's key goes to the relay, which encrypts it under a key made from
  its existing Cloudflare secret, stores it in the record and gives it out
  only when both records exist. The relay alone cannot read an answer, and
  one person alone cannot open the other's early.
- Records are the existing `GroupInvite` type, so there is no new CloudKit
  type, field or index. The relay only creates them, never changes them.
- Swaps belong to the phone, not to an account. Signing out of the vault
  keeps them; deleting the account, or "Erase my swaps", removes them.
- A photo or voice note is shrunk to 500 KB or less before it is locked, and
  the place and time are dropped from a photo. Locked, it is a record of its
  own (`swapmedia.<its hash>`), and the relay sends it only when one opened
  round is asked for alone, so checking for news stays small. On the phone it
  is a locked file, because the keychain is no place for a picture.
- A voice note from a browser is a WAV file. Browsers do not agree on
  anything smaller that an iPhone can play.
- Sounds are the ones built into iOS (`SwapFeel.swift`), so they follow the
  silent switch.
- The widget knows the names on the envelopes waiting and nothing else. It
  is redrawn when a push arrives or the app opens.
- The push says somebody sealed an answer and names nobody.

### Limits

- A dishonest relay could release a half early to somebody who has the link,
  or drop an answer. `site/limits.html` says so.
- Anyone with the link can answer as the invited person.
- If the relay's CloudKit key is replaced, swaps still waiting cannot open.
- The relay writes Production CloudKit. A debug build on a phone listens to
  Development, so its swap pushes never arrive. TestFlight builds are fine.
- Both answers must have been written by the same server, so nobody can
  plant a fake second answer straight into CloudKit to force an opening.

### Testing on a Mac

`node tools/swap-dev.mjs` serves the site and the real relay code with a
pretend CloudKit. A debug build started with
`SEAL_SWAP_RELAY=http://localhost:8787` uses it, and `SEAL_SWAP_LINK` opens
a link. `-SealDemoMode` alone puts one envelope from Emma on the home screen.

### Still to check on a real phone

The widget on the Lock Screen, the push, the link opening the app, the feel
of the haptics and sounds, the camera and the microphone. The worker and the
site deploy together (`npx wrangler deploy`).
