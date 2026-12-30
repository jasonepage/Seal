// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

//  SwapViews.swift
//  Seal
//
//  THE SWAP (PRODUCT.md section 20). One question, two sealed answers, one
//  reveal. No thread: the only thing to do after a reveal is ask the next
//  question, or keep this one.

/// What the home screen opens.
enum SwapSheet: Identifiable {
    case start
    case pair(String)
    var id: String { switch self { case .start: "start"; case .pair(let id): id } }
}

// MARK: - On the home screen

struct SwapSection: View {
    let onOpen: (SwapSheet) -> Void
    private var store: SwapStore { .shared }
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 10) {
            ForEach(store.sorted) { pair in
                Button { onOpen(.pair(pair.id)) } label: {
                    switch pair.status {
                    case .answer, .ready: waiting(pair)
                    case .waiting, .open: quiet(pair)
                    }
                }
                .buttonStyle(.plain)
            }
            Button { onOpen(.start) } label: {
                Label(store.pairs.isEmpty ? "Start a Swap" : "Swap with someone else", systemImage: "arrow.left.arrow.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SealSecondaryButtonStyle())
            if store.pairs.isEmpty {
                Text("One question, two sealed answers. Neither of you can read the other's until you have both answered.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20)
        // New envelopes show up while the person is looking.
        .task(id: scenePhase) {
            while scenePhase == .active, !Task.isCancelled {
                await store.refreshAll()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// The pull: a shut envelope with their name on it.
    private func waiting(_ pair: SwapPair) -> some View {
        VStack(spacing: 14) {
            SwapEnvelope(initial: String(pair.name.prefix(1)).uppercased(), width: 170)
            Text(pair.status == .ready ? "You both sealed. Crack it open." : "\(pair.name) sealed something for you.")
                .font(.system(.title3, design: .rounded, weight: .bold)).foregroundStyle(.white)
            Text(pair.status == .ready ? "You and \(pair.name)" : "Seal your answer to open it.")
                .font(.subheadline).foregroundStyle(SealTheme.brass)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24).padding(.horizontal, 16)
        .background(SealTheme.brass.opacity(0.10), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(SealTheme.brass.opacity(0.45)))
        .contentShape(Rectangle())
    }

    private func quiet(_ pair: SwapPair) -> some View {
        HStack(spacing: 14) {
            SwapEnvelope(cracked: pair.status == .open, width: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(pair.name).font(.headline).foregroundStyle(.white)
                Text(pair.status == .open ? "Your turn to ask" : "Sealed. Waiting for their answer")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.white.opacity(0.35))
        }
        .padding(14)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }
}

// MARK: - Shared pieces

/// The ink background, one scroll, and a Close button.
private struct SwapShell<Content: View, Menu: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder var menu: Menu
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            ZStack {
                SealTheme.ink.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 22) { content }
                        .padding(24)
                        .frame(maxWidth: 560).frame(maxWidth: .infinity)
                        .containerRelativeFrame(.horizontal)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close", action: onClose) }
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
        }
        .tint(SealTheme.brass)
        .preferredColorScheme(.dark)
    }
}

private struct SwapField: View {
    let prompt: String
    @Binding var text: String
    let limit: Int
    var lines: ClosedRange<Int> = 1...3

    var body: some View {
        TextField(prompt, text: $text, axis: .vertical)
            .lineLimit(lines)
            .font(.title3).foregroundStyle(.white)
            .padding(16)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.2)))
            .onChange(of: text) { _, new in if new.count > limit { text = String(new.prefix(limit)) } }
    }
}

/// Write the question, or shuffle one from the bank.
private struct SwapQuestionPicker: View {
    @Binding var question: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The question").font(.headline).foregroundStyle(.white)
            SwapField(prompt: "Write your own", text: $question, limit: SwapCrypto.questionLimit)
            HStack {
                Button { question = SwapQuestions.all.filter { $0 != question }.randomElement() ?? question } label: {
                    Label("Another one", systemImage: "shuffle")
                }
                Spacer()
                Button("Write my own") { question = "" }
            }
            .font(.subheadline.weight(.semibold))
        }
    }
}

private struct SwapSealButton: View {
    let ready: Bool
    let working: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if working { ProgressView().tint(SealTheme.ink) }
                Text(working ? "Sealing" : "Seal my answer")
            }
        }
        .buttonStyle(SealPrimaryButtonStyle())
        .disabled(!ready || working)
    }
}

private struct SwapErrorLine: View {
    let error: String?
    var body: some View {
        if let error {
            Text(error).font(.subheadline).foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

// MARK: - Start one

struct SwapStartView: View {
    let myRoot: RootIdentity
    let identity: IdentityManager
    let sync: SyncEngine
    let friends: [FriendStore.StoredFriend]
    let onSealed: (String) -> Void
    let onClose: () -> Void

    /// Made once, so trying again after a lost connection is the same swap.
    @State private var secret = SwapCrypto.newSecret()
    @State private var friend: RootIdentity?
    @State private var name = ""
    @State private var question = SwapQuestions.all.randomElement() ?? ""
    @State private var answer = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        SwapShell(title: "Start a Swap", onClose: onClose) {
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                Text("Who with?").font(.headline).foregroundStyle(.white)
                SwapField(prompt: "Their name", text: $name, limit: SwapCrypto.nameLimit, lines: 1...1)
                    .textContentType(.name)
                    .onChange(of: name) { _, new in if new != friend?.displayName { friend = nil } }
                if !friends.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(friends) { f in
                                Button(f.identity.displayName) { friend = f.identity; name = f.identity.displayName }
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .foregroundStyle(friend?.id == f.identity.id ? SealTheme.ink : .white)
                                    .background(friend?.id == f.identity.id ? SealTheme.brass : .white.opacity(0.12), in: Capsule())
                                    .accessibilityAddTraits(friend?.id == f.identity.id ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            SwapQuestionPicker(question: $question)
            VStack(alignment: .leading, spacing: 10) {
                Text("Your answer").font(.headline).foregroundStyle(.white)
                SwapField(prompt: "Be honest", text: $answer, limit: SwapCrypto.answerLimit, lines: 3...12)
                Text("Sealed until they answer too. You cannot change it after.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.6))
            }
            SwapErrorLine(error: error)
            SwapSealButton(ready: !blank(name) && !blank(question) && !blank(answer), working: working) { Task { await seal() } }
        }
        .interactiveDismissDisabled(working || !blank(answer))
    }

    private func seal() async {
        working = true; error = nil
        defer { working = false }
        let pair = SwapPair(secret: secret, role: "a", name: SwapStore.trimmed(name, SwapCrypto.nameLimit), friendHash: friend?.credentialIDHash)
        do {
            try await SwapStore.shared.seal(pair, question: question, answer: answer, myName: myRoot.displayName)
        } catch { self.error = error.localizedDescription; return }
        SealTheme.sealHaptic()
        if let friend {
            _ = await SwapStore.shared.deliver(pair, to: friend, from: myRoot, identity: identity, sync: sync)
        }
        onSealed(pair.id)
        await SwapStore.shared.ensureSubscriptions(sync: sync)
    }
}

// MARK: - One swap

struct SwapPairView: View {
    let id: String
    let myRoot: RootIdentity
    let sync: SyncEngine
    let onKeep: (SwapPair, SwapRound) -> Void
    let onClose: () -> Void

    private var store: SwapStore { .shared }
    @State private var question = SwapQuestions.all.randomElement() ?? ""
    @State private var answer = ""
    @State private var working = false
    @State private var error: String?
    @State private var asking = false
    @State private var cracked = false
    @State private var shown = false
    @State private var ending = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The one it was opened on is gone only after "End this Swap".
        if let pair = store.pair(id) {
            SwapShell(title: pair.name, onClose: onClose) {
                Menu {
                    Button("End this Swap", role: .destructive) { ending = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("More")
            } content: {
                switch pair.status {
                case .answer: answering(pair)
                case .waiting: waiting(pair)
                case .ready: reveal(pair)
                case .open: if asking { next(pair) } else { reveal(pair) }
                }
            }
            .interactiveDismissDisabled(working || !blank(answer))
            .confirmationDialog("End this Swap? It leaves this phone. \(pair.name) keeps what is already open.",
                                isPresented: $ending, titleVisibility: .visible) {
                Button("End this Swap", role: .destructive) { onClose(); store.end(id, sync: sync) }
            }
            // Quick while it is on screen, so both phones crack together.
            .task {
                while !Task.isCancelled {
                    try? await store.refresh(id)
                    try? await Task.sleep(for: .seconds(3))
                }
            }
            .onChange(of: pair.rounds.last?.number) { asking = false; cracked = false; shown = false }
        }
    }

    private func questionText(_ text: String) -> some View {
        Text(text).font(.system(.title2, design: .serif, weight: .semibold)).foregroundStyle(.white)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func answering(_ pair: SwapPair) -> some View {
        SwapEnvelope(initial: String(pair.name.prefix(1)).uppercased())
        Text("\(pair.name) sealed an answer to this.").font(.subheadline).foregroundStyle(SealTheme.brass)
        questionText(pair.rounds.last?.question ?? "")
        SwapField(prompt: "Your answer", text: $answer, limit: SwapCrypto.answerLimit, lines: 3...12)
        Text("Seal yours and both open. You cannot change it after.").font(.footnote).foregroundStyle(.white.opacity(0.6))
        SwapErrorLine(error: error)
        SwapSealButton(ready: !blank(answer), working: working) { Task { await seal(pair, question: nil) } }
    }

    @ViewBuilder private func waiting(_ pair: SwapPair) -> some View {
        SwapEnvelope(initial: String(myRoot.displayName.prefix(1)).uppercased())
        Text("Sealed.").font(.system(.title, design: .rounded, weight: .bold)).foregroundStyle(.white)
        questionText(pair.rounds.last?.question ?? "")
        Text("It opens for both of you the moment \(pair.name) answers.")
            .foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
        // One piece of text: a separate link gets lost when "Copy" is pasted.
        ShareLink(item: "\(pair.name), I sealed something for you. Answer the same question to open it.\n\(SwapCrypto.link(pair.secret).absoluteString)") {
            Label("Send \(pair.name) the link", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(SealPrimaryButtonStyle())
        Text(pair.friendHash == nil
             ? "They do not need Seal. Anyone with the link can answer, so send it only to \(pair.name)."
             : "If \(pair.name) has Seal on their phone it is there too. The link works either way.")
            .font(.footnote).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
    }

    @ViewBuilder private func reveal(_ pair: SwapPair) -> some View {
        let round = pair.rounds.last
        let open = cracked || pair.status == .open
        SwapEnvelope(cracked: open, initial: String(pair.name.prefix(1)).uppercased())
            .padding(.top, open ? 70 : 0)
            .task(id: pair.status) { if pair.status == .ready { await crack() } }
        questionText(round?.question ?? "")
        if shown || pair.status == .open, let round {
            side(pair.name, round.theirs ?? "", theirs: true)
            side("You", round.mine ?? "", theirs: false)
            Button("Ask the next question") { asking = true }.buttonStyle(SealPrimaryButtonStyle())
            Button(round.kept ? "Kept in your envelopes" : "Keep this one") {
                onKeep(pair, round)
                store.markKept(id)
            }
            .buttonStyle(SealSecondaryButtonStyle()).disabled(round.kept)
            Text(round.kept
                 ? "It is a letter to \(pair.name) in your envelopes. Seal it there and only their key opens it."
                 : "Puts it in an envelope that a real key locks.")
                .font(.footnote).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
        }
    }

    private func side(_ who: String, _ text: String, theirs: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(who).font(.subheadline.weight(.bold)).foregroundStyle(theirs ? SealTheme.brass : .white.opacity(0.6))
            Text(text).font(.system(.title3, design: .serif)).foregroundStyle(.white)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.white.opacity(theirs ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 16))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    @ViewBuilder private func next(_ pair: SwapPair) -> some View {
        SwapQuestionPicker(question: $question)
        SwapField(prompt: "Your answer first", text: $answer, limit: SwapCrypto.answerLimit, lines: 3...12)
        Text("Sealed until \(pair.name) answers too.").font(.footnote).foregroundStyle(.white.opacity(0.6))
        SwapErrorLine(error: error)
        SwapSealButton(ready: !blank(question) && !blank(answer), working: working) { Task { await seal(pair, question: question) } }
        Button("Back") { asking = false }.font(.subheadline)
    }

    private func crack() async {
        if !reduceMotion { try? await Task.sleep(for: .milliseconds(700)) }
        guard !Task.isCancelled else { return }
        SealTheme.sealHaptic()
        withAnimation(reduceMotion ? nil : .easeIn(duration: 0.6)) { cracked = true }
        if !reduceMotion { try? await Task.sleep(for: .milliseconds(650)) }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.6)) { shown = true }
        store.markSeen(id)
    }

    private func seal(_ pair: SwapPair, question: String?) async {
        working = true; error = nil
        defer { working = false }
        do {
            try await store.seal(pair, question: question, answer: answer, myName: myRoot.displayName)
            SealTheme.sealHaptic()
            answer = ""
            self.question = SwapQuestions.all.randomElement() ?? ""
        } catch { self.error = error.localizedDescription }
        await store.ensureSubscriptions(sync: sync)
    }
}
