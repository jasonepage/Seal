// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import UIKit
import ImageIO

//  SwapMedia.swift
//  Seal
//
//  Photos and voice notes in a swap: small enough to send, and kept on this
//  phone as locked files, because the keychain is no place for a picture.

enum SwapMedia {
    private static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "swaps", directoryHint: .isDirectory)
    }
    private static func url(_ secret: Data, _ round: Int, _ mine: Bool) -> URL {
        folder.appending(path: SwapCrypto.fileName(secret, round, mine: mine))
    }

    static func save(_ data: Data, _ secret: Data, round: Int, mine: Bool) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = url(secret, round, mine)
        try SwapCrypto.lockFile(data, secret).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // Like the rest of a swap, this stays on this phone.
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    static func load(_ secret: Data, round: Int, mine: Bool) -> Data? {
        (try? Data(contentsOf: url(secret, round, mine))).flatMap { try? SwapCrypto.openFile($0, secret) }
    }

    static func delete(_ secret: Data, round: Int) {
        for mine in [true, false] { try? FileManager.default.removeItem(at: url(secret, round, mine)) }
    }

    /// Any picture, small enough to send. Drawing it again drops the place
    /// and time a camera writes into the file.
    static func shrink(_ data: Data) -> Data? {
        for side in [1600, 1200, 900, 600] {
            guard let small = image(data, side: side) else { return nil }
            for quality in [0.75, 0.55, 0.4] {
                if let jpeg = small.jpegData(compressionQuality: quality), jpeg.count <= SwapCrypto.mediaLimit { return jpeg }
            }
        }
        return nil
    }

    /// Decoded no bigger than asked, so a hostile picture cannot fill memory.
    static func image(_ data: Data, side: Int = 1600) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: side,
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
