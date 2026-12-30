// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import UIKit
import AudioToolbox

//  SwapFeel.swift
//  Seal
//
//  What a swap feels and sounds like. The sounds are the ones already in
//  iOS, so they follow the silent switch and there is no audio file here.
//  To change one, change its number.

enum SwapFeel {
    private static func play(_ sound: SystemSoundID) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["SEAL_QUIET"] != nil { return }   // UI tests on a Mac
        #endif
        AudioServicesPlaySystemSound(sound)
    }

    /// The envelope moves: picking, shuffling, rattling, the wax straining.
    static func tick(_ strength: CGFloat = 0.6) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: strength)
        play(1104)
    }
    static func seal() { SealTheme.sealHaptic(); play(1001) }
    static func crack() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        play(1100)
    }
    static func reveal() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        play(1021)
    }
    static func keep() { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); play(1104) }
}
