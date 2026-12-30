// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import PhotosUI
import AVFoundation

//  SwapPieces.swift
//  Seal
//
//  What the swap screens are made of: the shell, the question picker, the
//  answer (words, a photo or a voice note), and an answer once it is open.

/// The ink background, one scroll, and a Close button.
struct SwapShell<Content: View, Menu: View>: View {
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

/// The one plain line that says what to do.
struct SwapLine: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(SealTheme.brass)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}

struct SwapQuestionText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(.title2, design: .serif, weight: .semibold)).foregroundStyle(.white)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}

struct SwapField: View {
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

struct SwapErrorLine: View {
    let error: String?
    var body: some View {
        if let error {
            Text(error).font(.subheadline).foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SwapSealButton: View {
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

private struct Chip: View {
    let text: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(text, action: action)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .foregroundStyle(on ? SealTheme.ink : .white)
            .background(on ? SealTheme.brass : .white.opacity(0.12), in: Capsule())
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

// MARK: - The question

/// One question, big. Tap for another from the same group, or write one.
struct SwapQuestionPicker: View {
    @Binding var question: String
    var used: Set<String> = []
    @State private var group: SwapQuestions.Group?
    @State private var writing = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Chip(text: "Surprise me", on: group == nil && !writing) { group = nil; another() }
                    ForEach(SwapQuestions.groups) { g in
                        Chip(text: g.name, on: group == g && !writing) { group = g; another() }
                    }
                    Chip(text: "Write my own", on: writing) { writing = true; question = ""; focused = true }
                }
            }
            if writing {
                SwapField(prompt: "Ask anything", text: $question, limit: SwapCrypto.questionLimit).focused($focused)
            } else {
                Button { another() } label: {
                    VStack(spacing: 14) {
                        SwapQuestionText(question).id(question)
                            .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading)).combined(with: .opacity))
                        Label("Next question", systemImage: "arrow.right").font(.subheadline.weight(.semibold)).foregroundStyle(SealTheme.brass)
                    }
                    .frame(maxWidth: .infinity, minHeight: 130)
                    .padding(18)
                    .background(SealTheme.brass.opacity(0.10), in: RoundedRectangle(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(SealTheme.brass.opacity(0.4)))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func another() {
        writing = false
        SwapFeel.tick()
        let all = group?.questions ?? SwapQuestions.all
        let fresh = all.filter { $0 != question && !used.contains($0) }
        withAnimation(.snappy(duration: 0.25)) { question = (fresh.isEmpty ? all.filter { $0 != question } : fresh).randomElement() ?? question }
    }
}

// MARK: - The answer

extension SwapAnswer { var isEmpty: Bool { data == nil && isBlank(text) } }

/// Words, and one photo or one voice note if they want.
struct SwapAnswerField: View {
    var prompt = "Be honest"
    @Binding var answer: SwapAnswer
    @State private var picked: PhotosPickerItem?
    @State private var camera = false
    @State private var voice = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SwapField(prompt: prompt, text: $answer.text, limit: SwapCrypto.answerLimit, lines: 3...12)
            if let kind = answer.kind, let data = answer.data {
                SwapMediaView(kind: kind, data: data)
                Button("Take it out", systemImage: "xmark.circle") { (answer.kind, answer.data) = (nil, nil) }
                    .font(.subheadline.weight(.semibold))
            } else {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $picked, matching: .images) { tile("Photo", "photo") }
                    Button { camera = true } label: { tile("Camera", "camera.fill") }
                    Button { voice = true } label: { tile("Voice", "mic.fill") }
                }
                .buttonStyle(.plain)
            }
            SwapErrorLine(error: problem)
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task { await use(photo: try? item.loadTransferable(type: Data.self)) }
        }
        .fullScreenCover(isPresented: $camera) {
            SystemCameraPicker(source: .camera) { image in
                camera = false
                if let image { Task { await use(photo: image.jpegData(compressionQuality: 0.9)) } }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $voice) {
            VoiceRecorderSheet(limit: SwapCrypto.voiceSeconds) { data in
                voice = false
                guard let data else { return }
                guard data.count <= SwapCrypto.mediaLimit else { problem = "That was too long to send. Try a shorter one."; return }
                problem = nil
                (answer.kind, answer.data) = (.voice, data)
            }
        }
    }

    private func use(photo: Data?) async {
        guard let photo, let small = SwapMedia.shrink(photo) else {
            problem = "That photo would not open. Pick a different one."
            return
        }
        problem = nil
        SwapFeel.tick()
        (answer.kind, answer.data) = (.photo, small)
    }

    private func tile(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
    }
}

struct SwapMediaView: View {
    let kind: SwapAnswer.Kind
    let data: Data
    var body: some View {
        switch kind {
        case .photo:
            if let image = SwapMedia.image(data) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Photo")
            } else { SwapErrorLine(error: "This photo would not open. Ask them to send it another way.") }
        case .voice: VoicePlayer(data: data)
        }
    }

    private struct VoicePlayer: View {
        let data: Data
        @State private var player: AVAudioPlayer?
        @State private var playing = false
        @State private var at = 0.0
        @State private var broken = false

        var body: some View {
            if broken {
                SwapErrorLine(error: "This voice note would not play. Ask them to send it another way.")
            } else {
                HStack(spacing: 14) {
                    Button { toggle() } label: {
                        Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 46))
                    }
                    .accessibilityLabel(playing ? "Pause" : "Play voice note")
                    ProgressView(value: min(at, player?.duration ?? 1), total: max(player?.duration ?? 1, 0.1))
                    Text("\(Int((player?.duration ?? 0).rounded()))s").font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                }
                .foregroundStyle(SealTheme.brass)
                .onAppear {
                    if player == nil { player = try? AVAudioPlayer(data: data); broken = player == nil }
                }
                .onDisappear { player?.pause(); playing = false }
                .task(id: playing) {
                    while playing, let player, !Task.isCancelled {
                        at = player.currentTime
                        if !player.isPlaying { playing = false; at = 0 }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
            }
        }

        private func toggle() {
            guard let player else { return }
            if playing { player.pause(); playing = false; return }
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            playing = player.play()
        }
    }
}

/// One person's answer, open.
struct SwapSideCard: View {
    let who: String
    let text: String
    let kind: SwapAnswer.Kind?
    let data: Data?
    let theirs: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(who).font(.subheadline.weight(.bold)).foregroundStyle(theirs ? SealTheme.brass : .white.opacity(0.6))
            if let kind {
                if let data { SwapMediaView(kind: kind, data: data) }
                else { SwapErrorLine(error: "This \(kind == .photo ? "photo" : "voice note") is not on this phone any more.") }
            }
            if !text.isEmpty {
                Text(text).font(.system(.title3, design: .serif)).foregroundStyle(.white)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.white.opacity(theirs ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 16))
    }

    init(_ name: String, _ round: SwapRound, secret: Data, theirs: Bool) {
        (who, self.theirs) = (name, theirs)
        (text, kind) = theirs ? (round.theirs ?? "", round.theirsKind) : (round.mine ?? "", round.mineKind)
        data = kind == nil ? nil : SwapMedia.load(secret, round: round.number, mine: !theirs)
    }
}
