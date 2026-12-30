// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import WidgetKit

//  SwapWidget.swift
//  SealWidget
//
//  A shut envelope with somebody's name on it. Tapping it opens that swap,
//  ready to answer. The app writes the names and asks for a redraw whenever
//  they change, so there is no timeline to speak of.

struct SwapEntry: TimelineEntry {
    let date: Date
    let waiting: [SwapWaiting]
    var first: SwapWaiting? { waiting.first }
    var url: URL { URL(string: "seal://swap/\(first?.tag ?? "start")")! }
    var line: String {
        guard let first else { return "Ask somebody something" }
        return first.answer ? "\(first.name) sealed something for you" : "You and \(first.name) both answered"
    }
    var todo: String {
        guard let first else { return "Tap to start a swap" }
        return first.answer ? "Tap to answer" : "Tap to crack it open"
    }
    var more: String? { waiting.count > 1 ? "and \(waiting.count - 1) more" : nil }
}

struct SwapProvider: TimelineProvider {
    private let sample = SwapEntry(date: .now, waiting: [.init(name: "Emma", answer: true, tag: "start")])
    func placeholder(in context: Context) -> SwapEntry { sample }
    func getSnapshot(in context: Context, completion: @escaping (SwapEntry) -> Void) {
        completion(context.isPreview ? sample : SwapEntry(date: .now, waiting: SwapShared.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SwapEntry>) -> Void) {
        completion(Timeline(entries: [SwapEntry(date: .now, waiting: SwapShared.read())], policy: .never))
    }
}

/// The envelope, small and flat: a widget cannot move.
private struct MiniEnvelope: View {
    let initial: String
    private let brass = Color(red: 0.851, green: 0.643, blue: 0.255)
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                RoundedRectangle(cornerRadius: w * 0.05).fill(Color(red: 0.93, green: 0.88, blue: 0.79))
                Path { p in
                    p.move(to: CGPoint(x: w * 0.02, y: h * 0.03))
                    p.addLine(to: CGPoint(x: w / 2, y: h * 0.6))
                    p.addLine(to: CGPoint(x: w * 0.98, y: h * 0.03))
                }
                .fill(Color(red: 0.86, green: 0.79, blue: 0.67))
                Circle().fill(brass).frame(width: w * 0.3)
                    .overlay(Text(initial).font(.system(size: w * 0.14, weight: .bold, design: .serif)).foregroundStyle(.black.opacity(0.5)))
                    .offset(y: h * 0.08)
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
    }
}

struct SwapWidgetView: View {
    let entry: SwapEntry
    @Environment(\.widgetFamily) private var family
    private var initial: String { String(entry.first?.name.prefix(1) ?? "").uppercased() }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: Label(entry.line, systemImage: "envelope.fill")
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: entry.first == nil ? "envelope" : "envelope.fill").font(.title3)
                        if let first = entry.first { Text(first.name).font(.caption2).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 6) }
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(entry.line)
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Label(entry.first?.name ?? "Seal", systemImage: "envelope.fill").font(.headline).lineLimit(1)
                    Text(entry.first == nil ? entry.line : entry.first!.answer ? "sealed something for you" : "answered too. It is ready").font(.caption).lineLimit(1)
                    Text(entry.todo).font(.caption2).opacity(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .systemMedium:
                HStack(spacing: 18) { MiniEnvelope(initial: initial).frame(width: 120); words(.leading) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            default:
                VStack(spacing: 8) { MiniEnvelope(initial: initial).frame(maxWidth: 92); words(.center) }
            }
        }
        .widgetURL(entry.url)
        .containerBackground(for: .widget) { Color(red: 0.047, green: 0.055, blue: 0.071) }
    }

    private func words(_ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 3) {
            Text(entry.line).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(.white)
                .multilineTextAlignment(side == .leading ? .leading : .center).lineLimit(2).minimumScaleFactor(0.7)
            Text([entry.todo, entry.more].compactMap { $0 }.joined(separator: ", ")).font(.caption2).foregroundStyle(Color(red: 0.851, green: 0.643, blue: 0.255))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

struct SwapWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SwapShared.widgetKind, provider: SwapProvider()) { SwapWidgetView(entry: $0) }
            .configurationDisplayName("Envelope waiting")
            .description("Who sealed something for you. Tap to answer.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
