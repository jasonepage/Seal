// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UserNotifications

//  SwapViews.swift
//  Seal
//
//  THE SWAP (PRODUCT.md section 20). One question, two sealed answers, one
//  reveal. No thread: the only thing to do after a reveal is ask the next
//  question, or keep this one.

// MARK: - Start one

struct SwapStartView: View {
    /// Set once the person has a vault: puts the swap straight into the app
    /// of somebody they have met.
    let deliver: ((SwapPair, RootIdentity) async -> Void)?
    let sync: SyncEngine
    let friends: [RootIdentity]
    let onSealed: (String) -> Void
    let onClose: () -> Void

    /// Made once, so trying again after a lost connection is the same swap.
    @State private var secret = SwapCrypto.newSecret()
    @State private var friend: RootIdentity?
    @State private var name = ""
    @State private var question: String
    @State private var answer = SwapAnswer()
    @State private var working = false
    @State private var error: String?

    init(question: String?, deliver: ((SwapPair, RootIdentity) async -> Void)?, sync: SyncEngine, friends: [RootIdentity],
         onSealed: @escaping (String) -> Void, onClose: @escaping () -> Void) {
        _question = State(initialValue: question ?? SwapQuestions.pick(1)[0])
        (self.deliver, self.sync, self.friends, self.onSealed, self.onClose) = (deliver, sync, friends, onSealed, onClose)
    }

    var body: some View {
        SwapShell(title: "Start a swap", onClose: onClose) {
        } content: {
            SwapLine("Pick a question, answer it first, then send it.")
            SwapQuestionPicker(question: $question)
            step("Your answer") { SwapAnswerField(answer: $answer) }
            step("Who is it for?") {
                SwapField(prompt: "Their first name", text: $name, limit: SwapCrypto.nameLimit, lines: 1...1)
                    .textContentType(.givenName)
                    .onChange(of: name) { _, new in if new != friend?.displayName { friend = nil } }
                if !friends.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(friends, id: \.credentialIDHash) { f in
                                let on = friend?.credentialIDHash == f.credentialIDHash
                                Button(f.displayName) { friend = f; name = f.displayName }
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .foregroundStyle(on ? SealTheme.ink : .white)
                                    .background(on ? SealTheme.brass : .white.opacity(0.12), in: Capsule())
                                    .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            SwapErrorLine(error: error)
            SwapSealButton(ready: !isBlank(name) && !isBlank(question) && !answer.isEmpty, working: working) { Task { await seal() } }
            Text("They cannot see it until they answer too. You cannot change it after.")
                .font(.footnote).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
        }
        .interactiveDismissDisabled(working || !answer.isEmpty)
    }

    private func step<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).foregroundStyle(.white)
            content()
        }
    }

    private func seal() async {
        working = true; error = nil
        defer { working = false }
        let pair = SwapPair(secret: secret, role: "a", name: SwapStore.trimmed(name, SwapCrypto.nameLimit), friendHash: friend?.credentialIDHash)
        do { try await SwapStore.shared.seal(pair, question: question, answer: answer) }
        catch { self.error = error.localizedDescription; return }
        SwapFeel.seal()
        if let friend { await deliver?(pair, friend) }
        onSealed(pair.id)
        await SwapStore.shared.listen(sync)
    }
}

// MARK: - One swap

struct SwapPairView: View {
    let id: String
    let sync: SyncEngine
    let onClose: () -> Void

    private var store: SwapStore { .shared }
    @State private var question = ""
    @State private var ideas: [String] = []
    @State private var answer = SwapAnswer()
    @State private var working = false
    @State private var error: String?
    @State private var asking = false
    @State private var cracking = false
    /// The open round on screen. It stays until they move on, even when the
    /// next envelope arrives while they read.
    @State private var reading: Int?
    @State private var cracked = false
    @State private var showTheirs = false
    @State private var showMine = false
    @State private var rattles: CGFloat = 0
    @State private var ending = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The one it was opened on is gone only after "End this swap".
        if let pair = store.pair(id) {
            SwapShell(title: pair.name, onClose: onClose) {
                Menu {
                    Button("End this swap", role: .destructive) { ending = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("More")
            } content: {
                if asking { next(pair) }
                else if let round = pair.rounds.first(where: { $0.number == reading }) { reveal(pair, round) }
                else {
                    switch pair.status {
                    case .answer: answering(pair)
                    case .waiting: waiting(pair)
                    case .ready, .open: if let round = pair.current { reveal(pair, round) }
                    }
                }
            }
            .interactiveDismissDisabled(working || !answer.isEmpty)
            .confirmationDialog("End this swap? It leaves this phone. \(pair.name) keeps what is already open.",
                                isPresented: $ending, titleVisibility: .visible) {
                Button("End this swap", role: .destructive) { onClose(); store.end(id, sync: sync) }
            }
            // Quick while it is on screen, so both phones crack together.
            .task {
                while !Task.isCancelled {
                    try? await store.refresh(id)
                    try? await Task.sleep(for: .seconds(3))
                }
            }
            .onAppear {
                if pair.status == .open { reading = pair.current?.number }
                ideas = SwapQuestions.pick(3, not: used(pair))
            }
        }
    }

    private func used(_ pair: SwapPair) -> Set<String> { Set(pair.rounds.map(\.question)) }

    @ViewBuilder private func answering(_ pair: SwapPair) -> some View {
        SwapEnvelope(initial: String(pair.name.prefix(1)).uppercased()).modifier(Breathing()).modifier(Rattle(count: rattles))
            .onTapGesture { rattle() }
        SwapLine("\(pair.name) already answered. Answer too and both open.")
        SwapQuestionText(pair.rounds.last?.question ?? "")
        SwapAnswerField(prompt: "Your answer", answer: $answer)
        SwapErrorLine(error: error)
        SwapSealButton(ready: !answer.isEmpty, working: working) { Task { await seal(pair, question: nil) } }
        Text("You cannot change it after.").font(.footnote).foregroundStyle(.white.opacity(0.6))
    }

    @ViewBuilder private func waiting(_ pair: SwapPair) -> some View {
        let sent = (pair.nudges ?? 0) > 0
        SwapEnvelope(initial: String(store.name.prefix(1)).uppercased()).modifier(Breathing()).modifier(Rattle(count: rattles))
            .onTapGesture { rattle() }
        Text("Sealed.").font(.system(.largeTitle, design: .rounded, weight: .bold)).foregroundStyle(.white)
        SwapLine(sent || pair.role == "b"
                 ? "Now \(pair.name) has to answer. It cracks open the second they do."
                 : "Send it to \(pair.name). It cracks open the second they answer.")
        SwapQuestionText(pair.rounds.last?.question ?? "")
        // One piece of text: a separate link gets lost when "Copy" is pasted.
        ShareLink(item: message(pair)) {
            Label(sent || pair.role == "b" ? "Nudge \(pair.name)" : "Send it to \(pair.name)",
                  systemImage: sent || pair.role == "b" ? "hand.tap.fill" : "square.and.arrow.up")
        }
        .buttonStyle(SealPrimaryButtonStyle())
        .simultaneousGesture(TapGesture().onEnded { SwapFeel.tick(); store.markNudged(id) })
        if pair.role == "a" {
            Text("\(pair.name) does not need the app. Anyone with the link can answer, so send it only to \(pair.name).")
                .font(.footnote).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
        }
        NotificationsOffCard(matters: true, line: "Turn them on and your phone tells you the second \(pair.name) answers.")
    }

    /// The link goes only to the person who was invited. The one who
    /// started it already has the swap in their app.
    private func message(_ pair: SwapPair) -> String {
        guard pair.role == "a" else { return "\(pair.name), I sealed an answer for you. Open Seal and answer to see it." }
        let words = ["\(pair.name), I answered this and sealed it. Answer the same question and we both get to look.",
                     "\(pair.name), your envelope is still shut. One answer opens it.",
                     "\(pair.name), I am dying to see what you say. Answer and it opens.",
                     "\(pair.name), there is an envelope with your name on it. One answer cracks it."]
        return words[(pair.nudges ?? 0) % words.count] + "\n" + SwapCrypto.link(pair.secret).absoluteString
    }

    @ViewBuilder private func reveal(_ pair: SwapPair, _ round: SwapRound) -> some View {
        let done = round.seen && !cracking
        let more = pair.rounds.contains { $0.number > round.number }
        let open = cracked || done
        let envelope = SwapEnvelope(cracked: open, initial: String(pair.name.prefix(1)).uppercased(), width: open ? 220 : 260)
            .modifier(Rattle(count: rattles))
            .padding(.top, open ? 70 : 30)
        if open { envelope } else {
            Button { Task { await crack(round.number) } } label: { envelope.modifier(Breathing()) }
                .buttonStyle(.plain).disabled(cracking)
                .accessibilityLabel("Crack the seal")
            SwapLine(cracking ? " " : "You both answered. Tap the seal to crack it.")
        }
        SwapQuestionText(round.question)
        Group {
            if showTheirs || done {
                SwapSideCard(pair.name, round, secret: pair.secret, theirs: true).transition(rise)
            }
            if showMine || done {
                SwapSideCard("You", round, secret: pair.secret, theirs: false).transition(rise)
            }
            if done {
                Button { store.keep(id, round.number); SwapFeel.keep() } label: {
                    Label(round.kept ? "Kept" : "Keep this one", systemImage: round.kept ? "heart.fill" : "heart")
                }
                .buttonStyle(SealSecondaryButtonStyle()).disabled(round.kept)
                Text("Swap number \(store.opened)").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                if more {
                    Button("\(pair.name) sent the next one. See it") {
                        (cracked, showTheirs, showMine) = (false, false, false)
                        reading = nil
                        SwapFeel.tick()
                    }
                    .buttonStyle(SealPrimaryButtonStyle())
                } else {
                Text("Ask \(pair.name) next").font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(ideas, id: \.self) { idea in SwapIdea(text: idea) { ask(idea) } }
                Button("More questions") { ask(SwapQuestions.pick(1, not: used(pair))[0]) }.buttonStyle(SealPrimaryButtonStyle())
                }
            }
        }
    }

    private var rise: AnyTransition { reduceMotion ? .opacity : .offset(y: 260).combined(with: .scale(scale: 0.85)).combined(with: .opacity) }

    @ViewBuilder private func next(_ pair: SwapPair) -> some View {
        SwapLine("Answer it first. \(pair.name) has to answer to see yours.")
        SwapQuestionPicker(question: $question, used: used(pair))
        SwapAnswerField(prompt: "Your answer first", answer: $answer)
        SwapErrorLine(error: error)
        SwapSealButton(ready: !isBlank(question) && !answer.isEmpty, working: working) { Task { await seal(pair, question: question) } }
        Button("Back") { asking = false }.font(.subheadline)
    }

    private func ask(_ q: String) { question = q; error = nil; SwapFeel.tick(); asking = true }

    private func rattle() {
        SwapFeel.tick()
        if !reduceMotion { withAnimation(.linear(duration: 0.4)) { rattles += 1 } }
    }

    /// The payoff: the wax strains three times, breaks, and the two answers
    /// come up out of the envelope, theirs first.
    private func crack(_ number: Int) async {
        guard !cracking else { return }
        cracking = true
        reading = number
        if !reduceMotion {
            for strength in [0.4, 0.7, 1.0] {
                SwapFeel.tick(strength)
                withAnimation(.linear(duration: 0.26)) { rattles += 1 }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        SwapFeel.crack()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.55)) { cracked = true }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 600))
        SwapFeel.reveal()
        withAnimation(.spring(duration: 0.7, bounce: 0.35)) { showTheirs = true }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 450))
        withAnimation(.spring(duration: 0.7, bounce: 0.35)) { showMine = true }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 500))
        store.markSeen(id, number)
        withAnimation(.easeOut(duration: 0.3)) { cracking = false }
    }

    private func seal(_ pair: SwapPair, question: String?) async {
        working = true; error = nil
        defer { working = false }
        do {
            try await store.seal(pair, question: question, answer: answer)
            SwapFeel.seal()
            answer = SwapAnswer()
            (asking, reading, cracked, showTheirs, showMine) = (false, nil, false, false, false)
            ideas = SwapQuestions.pick(3, not: used(pair))
        } catch { self.error = error.localizedDescription; return }
        await store.listen(sync)
    }
}

/// A question, one tap from being asked.
struct SwapIdea: View {
    let text: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(text).font(.system(.body, design: .serif, weight: .semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "arrow.right").foregroundStyle(SealTheme.brass)
            }
            .padding(16)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
