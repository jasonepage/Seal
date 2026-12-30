// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

//  SwapHomeView.swift
//  Seal
//
//  THE FRONT OF THE APP (PRODUCT.md section 20). The envelopes waiting for
//  you, one button to start a swap, how many you have opened, and the ones
//  you kept. It needs a name and nothing else: no account, no key. The
//  vault (letters, key holders) is the other tab.

enum SwapSheet: Identifiable {
    case start(String?)
    case pair(String)
    case kept
    var id: String { switch self { case .start: "start"; case .pair(let id): id; case .kept: "kept" } }
}

struct SwapHomeView: View {
    let sync: SyncEngine
    var friends: [RootIdentity] = []
    var deliver: ((SwapPair, RootIdentity) async -> Void)?
    /// Something in the vault is waiting on this person, in plain words.
    var vaultLine: String?
    let onVault: () -> Void
    /// Makes a kept swap a letter in the vault. Nil without one.
    var onLock: ((KeptSwap) -> Void)?
    /// The reviewer code, typed as a name.
    let onDemo: () -> Void

    private var store: SwapStore { .shared }
    @State private var sheet: SwapSheet?
    @State private var error: String?
    @State private var ideas = SwapQuestions.pick(3)
    @State private var renaming = false
    @State private var erasing = false
    @State private var draft = ""
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.parentMode) private var parentMode

    var body: some View {
        NavigationStack {
            ZStack {
                SealTheme.ink.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) { if store.name.isEmpty { welcome } else { home } }
                        .padding(20)
                        .frame(maxWidth: 560).frame(maxWidth: .infinity)
                        .containerRelativeFrame(.horizontal)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(store.name.isEmpty ? "" : "Swaps").navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                if !store.name.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("Change my name", systemImage: "pencil") { draft = store.name; renaming = true }
                            Button("Erase my swaps", systemImage: "trash", role: .destructive) { erasing = true }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("More")
                    }
                }
            }
        }
        .tint(SealTheme.brass)
        .preferredColorScheme(.dark)
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .start(let question):
                    SwapStartView(question: question, deliver: deliver, sync: sync, friends: friends,
                                  onSealed: { sheet = .pair($0) }, onClose: { sheet = nil })
                case .pair(let id):
                    SwapPairView(id: id, sync: sync, onClose: { sheet = nil })
                case .kept:
                    KeptSwapsView(onLock: { swap in sheet = nil; if let onLock { onLock(swap) } else { onVault() } },
                                  onClose: { sheet = nil })
                }
            }
            .environment(\.parentMode, parentMode)
            .parentTypeScale()
        }
        .alert("Change my name", isPresented: $renaming) {
            TextField("Your name", text: $draft)
            Button("Save") { if !isBlank(draft) { store.rename(draft) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("People see it on the next envelope you seal.") }
        .confirmationDialog("Erase every swap on this phone? Your kept swaps go too, and nobody can bring them back.",
                            isPresented: $erasing, titleVisibility: .visible) {
            Button("Erase my swaps", role: .destructive) { store.erase(sync: sync) }
        }
        .alert("Could not open that link", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
        .onAppear { openLink() }
        .onReceive(NotificationCenter.default.publisher(for: SwapStore.linkArrived)) { _ in openLink() }
        .onChange(of: store.wanted, initial: true) { openWanted() }
        // New envelopes show up while the person is looking.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await store.ensureSubscriptions(sync: sync)
            while !Task.isCancelled {
                await store.refreshAll()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    // MARK: - The first time

    @ViewBuilder private var welcome: some View {
        SwapEnvelope(initial: String(draft.prefix(1)).uppercased(), width: 200).modifier(Breathing()).padding(.top, 24)
        Text("One question.\nTwo sealed answers.").font(.system(.largeTitle, design: .rounded, weight: .bold)).foregroundStyle(.white)
            .multilineTextAlignment(.center)
        Text("Answer first, then send it to somebody. Neither of you sees the other's answer until you both have.")
            .foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
        SwapField(prompt: "Your first name", text: $draft, limit: SwapCrypto.nameLimit, lines: 1...1)
            .textContentType(.givenName)
            // A field that grows takes Return as a new line. Here it means go.
            .onChange(of: draft) { _, new in if new.contains("\n") { draft = new.replacingOccurrences(of: "\n", with: ""); begin() } }
        Button("Start") { begin() }.buttonStyle(SealPrimaryButtonStyle()).disabled(isBlank(draft))
        Text("No account. No password.").font(.footnote).foregroundStyle(.white.opacity(0.6))
    }

    private func begin() {
        guard !isBlank(draft) else { return }
        if SwapStore.trimmed(draft, 60).caseInsensitiveCompare(DemoFixtures.accessCode) == .orderedSame { onDemo(); return }
        store.rename(draft)
        draft = ""
        SwapFeel.tick()
        sheet = .start(nil)
    }

    // MARK: - Every time after

    @ViewBuilder private var home: some View {
        let onMe = store.sorted.filter { $0.status == .ready || $0.status == .answer }
        let quiet = store.sorted.filter { $0.status == .open || $0.status == .waiting }
        SwapLine(nextLine(onMe, quiet))
        if let vaultLine {
            Button(action: onVault) {
                Label(vaultLine, systemImage: "lock.fill").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain).foregroundStyle(.orange)
        }
        ForEach(onMe) { pair in Button { open(pair) } label: { waiting(pair) }.buttonStyle(.plain) }
        Button { SwapFeel.tick(); sheet = .start(nil) } label: { Label("Start a swap", systemImage: "arrow.left.arrow.right") }
            .buttonStyle(SealPrimaryButtonStyle())
        ForEach(quiet) { pair in Button { open(pair) } label: { row(pair) }.buttonStyle(.plain) }
        if store.opened > 0 || !store.kept.isEmpty {
            HStack(spacing: 12) {
                tile("\(store.opened)", store.opened == 1 ? "swap opened" : "swaps opened", "envelope.open.fill")
                Button { sheet = .kept } label: { tile("\(store.kept.count)", "kept", "heart.fill") }.buttonStyle(.plain)
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Ask somebody").font(.headline).foregroundStyle(.white)
                Spacer()
                Button("Others", systemImage: "shuffle") { SwapFeel.tick(); withAnimation { ideas = SwapQuestions.pick(3, not: Set(ideas)) } }
                    .font(.subheadline.weight(.semibold))
            }
            ForEach(ideas, id: \.self) { idea in SwapIdea(text: idea) { SwapFeel.tick(); sheet = .start(idea) } }
        }
        .padding(.top, 8)
    }

    private func nextLine(_ onMe: [SwapPair], _ quiet: [SwapPair]) -> String {
        if let first = onMe.first {
            return onMe.count > 1 ? "\(onMe.count) envelopes are waiting for you."
                : first.status == .ready ? "It is ready. Crack it open." : "Answer \(first.name) to open it."
        }
        if let turn = quiet.first(where: { $0.status == .open }) { return "Your turn to ask \(turn.name) something." }
        return quiet.isEmpty ? "Pick a question and send it to somebody." : "Waiting on them. Start another while you wait."
    }

    private func open(_ pair: SwapPair) { SwapFeel.tick(); sheet = .pair(pair.id) }

    /// The pull: a shut envelope with their name on it.
    private func waiting(_ pair: SwapPair) -> some View {
        VStack(spacing: 14) {
            SwapEnvelope(initial: String(pair.name.prefix(1)).uppercased(), width: 170).modifier(Breathing())
            Text(pair.status == .ready ? "You and \(pair.name) both answered." : "\(pair.name) sealed something for you.")
                .font(.system(.title3, design: .rounded, weight: .bold)).foregroundStyle(.white)
            SwapLine(pair.status == .ready ? "Tap to crack it open" : "Tap to answer")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24).padding(.horizontal, 16)
        .background(SealTheme.brass.opacity(0.10), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(SealTheme.brass.opacity(0.45)))
        .contentShape(Rectangle())
    }

    private func row(_ pair: SwapPair) -> some View {
        HStack(spacing: 14) {
            SwapEnvelope(cracked: pair.status == .open, width: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(pair.name).font(.headline).foregroundStyle(.white)
                Text(pair.status == .open ? "Your turn to ask" : "Sealed. Tap to nudge them")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.white.opacity(0.35))
        }
        .padding(14)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }

    private func tile(_ number: String, _ label: String, _ symbol: String) -> some View {
        VStack(spacing: 4) {
            Text(number).font(.system(.largeTitle, design: .rounded, weight: .bold)).foregroundStyle(.white).contentTransition(.numericText())
            Label(label, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(SealTheme.brass)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 16)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - Links, the widget, notifications

    private func openLink() {
        Task {
            do {
                guard let id = try await store.joinPending() else { return }
                sheet = .pair(id)
                await store.listen(sync)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func openWanted() {
        guard let tag = store.wanted else { return }
        store.wanted = nil
        guard let pair = store.pairs.first(where: { $0.tag == tag }) else {
            if tag == "start", !store.name.isEmpty { sheet = .start(nil) }
            return
        }
        sheet = .pair(pair.id)
    }
}

// MARK: - The ones worth keeping

struct KeptSwapsView: View {
    let onLock: (KeptSwap) -> Void
    let onClose: () -> Void
    private var store: SwapStore { .shared }
    @State private var open: String?
    @State private var removing: KeptSwap?

    var body: some View {
        SwapShell(title: "Kept swaps", onClose: onClose) {
        } content: {
            SwapLine(store.kept.isEmpty ? "After a swap opens, tap Keep this one and it lives here." : "Tap one to read it again.")
            ForEach(store.kept) { swap in
                VStack(spacing: 14) {
                    Button { withAnimation(.snappy) { open = open == swap.id ? nil : swap.id } } label: {
                        HStack(spacing: 14) {
                            SwapEnvelope(cracked: open == swap.id, initial: String(swap.name.prefix(1)).uppercased(), width: 52)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(swap.round.question).font(.system(.body, design: .serif, weight: .semibold)).foregroundStyle(.white)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Text("\(swap.name), \(swap.date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.white.opacity(0.6))
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if open == swap.id {
                        SwapSideCard(swap.name, swap.round, secret: swap.secret, theirs: true)
                        SwapSideCard("You", swap.round, secret: swap.secret, theirs: false)
                        Button { onLock(swap) } label: { Label(swap.locked ? "In your vault" : "Lock it in your vault", systemImage: "key.fill") }
                            .buttonStyle(SealSecondaryButtonStyle()).disabled(swap.locked)
                        Button("Stop keeping it", role: .destructive) { removing = swap }.font(.subheadline)
                    }
                }
                .padding(16)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .confirmationDialog("Stop keeping this one?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Stop keeping it", role: .destructive) { if let removing { store.unkeep(removing.id) } }
        }
    }
}
