// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import RNSKit

extension RadioModel {
    /// A radio that exists only on the screen, for the design boards. It sends nothing and asks for no
    /// permission. Debug builds only.
    ///
    /// - Parameters:
    ///   - configuration: The chosen radio; nil for none yet.
    ///   - isConfirmed: Whether the radio was on before, so that a failure is none of the first attempt.
    ///   - statuses: What the radio says at each connection, by its number from zero and by the settings
    ///     it is asked for.
    ///   - delay: Seconds before it says so, from the second connection on.
    public static func demo(
        _ configuration: RadioConfiguration?, isConfirmed: Bool = false, delay: TimeInterval = 1,
        statuses: @escaping @MainActor (Int, RNodeSettings) -> [RadioStatus]
    ) -> RadioModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("demo-radio-\(UUID().uuidString)")
        if isConfirmed, let configuration {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(Confirmed(way: configuration.way, settings: configuration.settings))
                .write(to: directory.appendingPathComponent("radio.json"))
        }
        var count = 0
        let model = RadioModel(directory: directory, delays: [3600]) { asked in
            let number = count
            count += 1
            let words = statuses(number, asked.settings)
            let (stream, continuation) = AsyncStream<RadioStatus>.makeStream()
            Task {
                if number > 0 { try? await Task.sleep(for: .seconds(delay)) }
                for word in words {
                    continuation.yield(word)
                    if case .off = word { continuation.finish() }
                }
            }
            return stream
        } stop: {}
        if model.configuration != nil { model.connectSaved() } else if let configuration { model.use(configuration) }
        return model
    }

    /// A saved radio that was on before.
    private struct Confirmed: Encodable {
        let way: RadioConfiguration.Way
        let settings: RNodeSettings
        var isConfirmed = true
    }
}
#endif
