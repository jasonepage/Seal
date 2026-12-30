// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

//  SwapEnvelope.swift
//  Seal
//
//  The envelope whose wax cracks. Drawn, not a picture, because the seal has
//  to break in two. Decoration only: hidden from VoiceOver, and still when
//  Reduce Motion is on.

struct SwapEnvelope: View {
    var cracked = false
    var initial = ""
    var width: CGFloat = 220

    private let paper = Color(red: 0.93, green: 0.88, blue: 0.79)
    private let fold = Color(red: 0.86, green: 0.79, blue: 0.67)

    var body: some View {
        let height = width * 0.66, wax = width * 0.27
        ZStack {
            // Back to front: the inside, the flap, the letter, the pocket.
            Rectangle().fill(Color(red: 0.70, green: 0.61, blue: 0.47))
                .clipShape(RoundedRectangle(cornerRadius: width * 0.04))
            Flap(depth: 0.6).fill(fold)
                .rotation3DEffect(.degrees(cracked ? 178 : 0), axis: (1, 0, 0), anchor: .top, perspective: 0.4)
            VStack(spacing: width * 0.05) {
                ForEach(0..<3, id: \.self) { _ in Capsule().fill(.black.opacity(0.16)).frame(height: width * 0.012) }
            }
            .padding(width * 0.09)
            .frame(width: width * 0.86, height: height * 0.86, alignment: .top)
            .background(Color(red: 0.99, green: 0.97, blue: 0.92), in: RoundedRectangle(cornerRadius: width * 0.02))
            .offset(y: cracked ? -height * 0.42 : 0)
            .opacity(cracked ? 1 : 0)
            Pocket(depth: 0.6).fill(paper)
                .clipShape(RoundedRectangle(cornerRadius: width * 0.04))
            ForEach([true, false], id: \.self) { left in
                ZStack {
                    Circle().fill(SealTheme.brass.gradient)
                    Circle().strokeBorder(.black.opacity(0.18), lineWidth: wax * 0.07).padding(wax * 0.09)
                    Text(initial).font(.system(size: wax * 0.42, weight: .bold, design: .serif))
                        .foregroundStyle(.black.opacity(0.45))
                }
                .frame(width: wax, height: wax)
                .clipShape(WaxHalf(left: left))
                .rotationEffect(.degrees(cracked ? (left ? -38 : 38) : 0))
                .offset(x: cracked ? (left ? -wax * 0.9 : wax * 0.9) : 0, y: cracked ? wax * 1.6 : 0)
                .opacity(cracked ? 0 : 1)
            }
            .offset(y: height * 0.08)
        }
        .frame(width: width, height: height)
        .compositingGroup()
        .shadow(color: SealTheme.brass.opacity(cracked ? 0.5 : 0.2), radius: cracked ? 30 : 14)
        .accessibilityHidden(true)
    }

    private struct Flap: Shape {
        let depth: CGFloat
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: r.width * 0.015, y: r.height * 0.018))
                p.addLine(to: CGPoint(x: r.midX, y: r.height * depth))
                p.addLine(to: CGPoint(x: r.width * 0.985, y: r.height * 0.018))
                p.addLine(to: CGPoint(x: r.width * 0.96, y: r.minY))
                p.addLine(to: CGPoint(x: r.width * 0.04, y: r.minY))
                p.closeSubpath()
            }
        }
    }

    /// The front, cut to where the flap lies.
    private struct Pocket: Shape {
        let depth: CGFloat
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: r.origin)
                p.addLine(to: CGPoint(x: r.midX, y: r.height * depth))
                p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
                p.closeSubpath()
            }
        }
    }

    /// Half of the wax, split along a jagged line.
    private struct WaxHalf: Shape {
        let left: Bool
        func path(in r: CGRect) -> Path {
            let jag: [(CGFloat, CGFloat)] = [(0.52, 0), (0.44, 0.2), (0.56, 0.4), (0.45, 0.6), (0.55, 0.8), (0.48, 1)]
            return Path { p in
                p.move(to: CGPoint(x: left ? r.minX : r.maxX, y: r.minY))
                for (x, y) in jag { p.addLine(to: CGPoint(x: r.width * x, y: r.height * y)) }
                p.addLine(to: CGPoint(x: left ? r.minX : r.maxX, y: r.maxY))
                p.closeSubpath()
            }
        }
    }
}
