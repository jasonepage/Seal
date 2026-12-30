// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

//  SwapRelay.swift
//  Seal
//
//  The two calls The Swap makes to the relay on sealmessenger.com
//  (worker/swap.js). The app goes through it too, not straight to CloudKit:
//  the relay is what keeps each answer shut until both are sealed, and what
//  makes a sealed answer impossible to change afterwards.

struct SwapRelay {
    struct Names: Codable { let first: String; let second: String }
    struct Round: Codable { var first: SwapSide?; var second: SwapSide? }

    enum Failure: LocalizedError {
        case taken
        case linkUsed
        case askedFirst(String)
        case nothingThere
        case offline
        case busy
        case tooMany
        var errorDescription: String? {
            switch self {
            case .taken: "Somebody already answered this one."
            case .linkUsed: "Somebody already answered this with your link. Ask for a new swap."
            case .askedFirst(let name): "\(name) asked you something first. Answer theirs, then ask yours."
            case .nothingThere: "There is no envelope behind that link. Ask them to send it again."
            case .offline: "You are not online. Nothing is lost. Get a signal and try again."
            case .busy: "That did not go through. Nothing is lost. Try again in a moment."
            case .tooMany: "That was a lot at once. Wait a minute, then try again."
            }
        }
    }

    var seal: (SwapSealRequest) async throws -> Void
    var read: ([Names]) async throws -> [Round]

    /// A debug build can talk to tools/swap-dev.mjs on this Mac.
    static let devSite: URL? = {
        #if DEBUG
        ProcessInfo.processInfo.environment["SEAL_SWAP_RELAY"].flatMap(URL.init(string:))
        #else
        nil
        #endif
    }()
    static let site = devSite ?? URL(string: "https://sealmessenger.com")!

    static let live = SwapRelay(
        seal: { request in
            struct Answer: Decodable { let ok: Bool; let taken: Bool? }
            let answer: Answer = try await post("seal", request)
            if answer.taken == true { throw Failure.taken }
            guard answer.ok else { throw Failure.busy }
        },
        read: { names in
            struct Answer: Decodable { let ok: Bool; let rounds: [Round]? }
            let answer: Answer = try await post("read", ["rounds": names])
            guard answer.ok, let rounds = answer.rounds, rounds.count == names.count else {
                throw Failure.busy
            }
            return rounds
        })

    private static func post<Body: Encodable, Answer: Decodable>(_ path: String, _ body: Body) async throws -> Answer {
        var request = URLRequest(url: site.appending(path: "relay/swap/\(path)"), timeoutInterval: 40)
        request.httpMethod = "POST"
        request.setValue(site.absoluteString, forHTTPHeaderField: "Origin")
        request.httpBody = try JSONEncoder().encode(body)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch let error as URLError where error.code == .cancelled { throw error }
        catch let error as URLError where error.code == .timedOut { throw Failure.busy }
        catch { throw Failure.offline }
        if (response as? HTTPURLResponse)?.statusCode == 429 { throw Failure.tooMany }
        do { return try JSONDecoder().decode(Answer.self, from: data) }
        catch { throw Failure.busy }
    }

    /// The same rules in memory: for the self-tests, and for the demo, which
    /// never touches the network.
    static func memory() -> SwapRelay {
        final class Box { var records: [String: SwapSealRequest] = [:] }
        let box = Box()
        return SwapRelay(
            seal: { request in
                if let there = box.records[request.name] {
                    if there.answer != request.answer { throw Failure.taken }
                    return
                }
                box.records[request.name] = request
            },
            read: { names in
                names.map { n in
                    let pair = [box.records[n.first], box.records[n.second]]
                    let both = pair.allSatisfy { $0 != nil }
                    let sides = pair.map { r in r.map { SwapSide(note: $0.note, answer: $0.answer, half: both ? $0.half : nil) } }
                    return Round(first: sides[0], second: sides[1])
                }
            })
    }
}
