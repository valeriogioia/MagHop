// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// Which voice notes offer Transcribe (RM-088): every playable received or sent recording on
/// this device, late arrivals included. Drafts are not stored messages, so they never qualify;
/// incomplete, unverified, removed and unsupported audio do not either.
public enum VoiceTranscriptEligibility {
    /// The voice note of `message` that Transcribe applies to, or nil when there is none.
    ///
    /// - Parameters:
    ///   - message: The stored message.
    ///   - localByteCount: The size of the private copy on this device, nil when missing;
    ///     only a copy of exactly the recorded size is complete.
    public static func note(of message: StoredMessage, localByteCount: Int?) -> StoredAttachment? {
        guard let note = message.attachments?.first(where: { $0.kind == .audio }) else { return nil }
        return canTranscribe(note, in: message, localByteCount: localByteCount) ? note : nil
    }

    /// Whether `attachment` of `message` can be transcribed now.
    ///
    /// - Parameters:
    ///   - attachment: The attachment record.
    ///   - message: The message that carries it.
    ///   - localByteCount: The size of the private copy on this device, nil when missing.
    public static func canTranscribe(_ attachment: StoredAttachment, in message: StoredMessage, localByteCount: Int?) -> Bool {
        guard attachment.kind == .audio, !attachment.isRemoved, attachment.usability == .ready,
              attachment.audioMode == LXMFAudioMode.opusOgg else { return false }
        // A received note must carry a verified signature: not one still waiting for the
        // sender's key, nor an invalid one.
        guard SignatureNotice(message) == .none else { return false }
        guard let localByteCount, localByteCount > 0, localByteCount == attachment.size else { return false }
        return true
    }
}

/// When a new voice note is transcribed without a tap (RM-088, Automatic transcription):
/// only received notes that arrive after the setting was turned on, verified, complete and
/// playable, while speech access is granted. No backlog and never our own notes.
public enum AutoTranscriptionPolicy {
    /// Whether the voice note of `message` should be transcribed automatically.
    ///
    /// - Parameters:
    ///   - message: The stored message, just received or just verified.
    ///   - localByteCount: The size of the private copy of its voice note.
    ///   - isEnabled: Whether Automatic transcription is on.
    ///   - enabledAt: When it was last turned on; earlier arrivals are backlog.
    ///   - access: The current speech recognition access.
    ///   - hasTranscript: Whether a transcript is saved for it already.
    public static func shouldTranscribe(
        _ message: StoredMessage, localByteCount: Int?, isEnabled: Bool, enabledAt: Date?, access: SpeechAccess, hasTranscript: Bool
    ) -> Bool {
        guard isEnabled, access == .granted, !hasTranscript, message.direction == .inbound else { return false }
        guard let enabledAt, let arrival = message.receivedAt, arrival >= enabledAt else { return false }
        return VoiceTranscriptEligibility.note(of: message, localByteCount: localByteCount) != nil
    }
}

/// The person's speech recognition access, as the system reports it.
public enum SpeechAccess: String, Equatable, Sendable {
    /// Never asked: Continue may ask once.
    case notDetermined
    /// Allowed.
    case granted
    /// Refused or restricted: Open Settings, never another prompt.
    case denied
}

/// Why a transcription did not produce words, each shown inline in the bubble.
public enum VoiceTranscriptionError: Error, Equatable, Sendable {
    /// The recording holds no recognisable speech: "No speech recognised", Try again.
    case noSpeech
    /// On-device recognition is not available for the language: "Language unavailable",
    /// Change language.
    case languageUnavailable
    /// Speech access is off: "Speech access off", Open Settings.
    case accessDenied
    /// Anything else, recognition or decoding: "Couldn’t transcribe", Try again.
    case failed

    /// The short status in the bubble.
    public var status: String {
        switch self {
        case .noSpeech: return "No speech recognised"
        case .languageUnavailable: return "Language unavailable"
        case .accessDenied: return "Speech access off"
        case .failed: return "Couldn’t transcribe"
        }
    }

    /// The action beside the status.
    public var action: String {
        switch self {
        case .noSpeech, .failed: return "Try again"
        case .languageUnavailable: return "Change language"
        case .accessDenied: return "Open Settings"
        }
    }

    /// What VoiceOver reads for the status: the full explanation where the line is compact.
    public var spokenStatus: String {
        switch self {
        case .languageUnavailable: return VoiceTranscriptText.languageUnavailable
        default: return status
        }
    }
}

/// The transcription language: Automatic (the device language) or one chosen language.
public enum VoiceTranscriptionLanguage: Equatable, Hashable, Sendable {
    /// The current device language.
    case automatic
    /// A chosen language, by identifier ("it-IT", "en-US").
    case specific(String)

    /// The languages Settings offers before the device reports its own list.
    public static let suggested: [VoiceTranscriptionLanguage] = [
        .automatic, .specific("en-US"), .specific("fr-FR"), .specific("de-DE"), .specific("it-IT"), .specific("es-ES"),
    ]

    /// The value saved in UserDefaults: "automatic" or the identifier.
    public var storedValue: String {
        switch self {
        case .automatic: return "automatic"
        case .specific(let identifier): return identifier
        }
    }

    /// Reads a saved value; anything empty or unknown is Automatic.
    public init(storedValue: String?) {
        guard let storedValue, !storedValue.isEmpty, storedValue != "automatic" else {
            self = .automatic
            return
        }
        self = .specific(storedValue)
    }

    /// The row title: "Automatic" or the language's English name.
    public var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .specific(let identifier): return Self.displayName(of: identifier)
        }
    }

    /// The locale to recognise with, Automatic resolving to `deviceLocale`.
    public func locale(deviceLocale: Locale = Self.deviceLanguageLocale()) -> Locale {
        switch self {
        case .automatic: return deviceLocale
        case .specific(let identifier): return Locale(identifier: identifier)
        }
    }

    /// The language the person chose for the device, as a locale ("it-IT").
    ///
    /// `Locale.current` follows the app's own localization, and the app ships in English only,
    /// so on an Italian iPhone it reads English and speech would be recognised as English.
    /// The first preferred language is the device's own choice.
    ///
    /// - Parameter preferred: The preferred languages, most preferred first.
    /// - Returns: The first preferred language, else `Locale.current`.
    public static func deviceLanguageLocale(preferred: [String] = Locale.preferredLanguages) -> Locale {
        guard let first = preferred.first, !first.isEmpty else { return .current }
        return Locale(identifier: first)
    }

    /// The English name of a language identifier without its region ("Italian"), else the
    /// identifier itself.
    public static func displayName(of identifier: String) -> String {
        let english = Locale(identifier: "en")
        let language = Locale(identifier: identifier).language.languageCode?.identifier ?? identifier
        return english.localizedString(forLanguageCode: language) ?? identifier
    }
}

/// The words of the transcription screens (RM-088), as the hand-off gives them.
public enum VoiceTranscriptText {
    /// The action of an idle note.
    public static let transcribe = "Transcribe"
    /// While recognising.
    public static let transcribing = "Transcribing…"
    /// While language resources download.
    public static let preparing = "Preparing transcription…"
    /// The in-place explanation on the first request.
    public static let consent = "Transcription happens on this device. No audio or text is sent."
    /// The full explanation of an unavailable language.
    public static let languageUnavailable = "Transcription isn’t available for this language."
    /// The picker's explanation after an unavailable language.
    public static let chooseLanguage = "Transcription isn’t available for this language. Choose another language for this note."
    /// The Message info row.
    public static let infoRow = "Transcribed on this device"
    /// The hint under Automatic transcription.
    public static let automaticHint = "Applies only to new voice notes you receive."
    /// The Settings note about local data.
    public static let deviceNote = "Audio and transcripts stay here. Save and Share include only the original audio."
    /// The hint under the language list.
    public static let languageHint = "This choice applies to new transcripts. Some languages need a download before first use."
    /// The line shown when speech access is off in Settings.
    public static let accessOff = "Speech recognition is off."

    /// The transcript in the bubble, between typographic quotation marks.
    public static func quoted(_ text: String) -> String {
        "“\(text)”"
    }

    /// "Voice note (0:23)", or "Voice note" when the duration is unknown: the chat list and
    /// notification label of a voice note without a caption. It never holds a transcript.
    public static func previewLabel(duration: TimeInterval?) -> String {
        guard let duration, duration.isFinite, duration > 0 else { return "Voice note" }
        return "Voice note (\(VoiceNoteText.clock(duration)))"
    }

    /// What VoiceOver reads for a voice note: "Voice note, 23 seconds. Transcript: …" with
    /// the visible transcript, or without it when hidden or absent.
    public static func spokenLabel(duration: TimeInterval?, transcript: String?) -> String {
        var label = "Voice note"
        if let duration, duration > 0 {
            label += ", \(VoiceNoteText.spokenDuration(duration))"
        }
        if let transcript, !transcript.isEmpty {
            label += ". Transcript: \(transcript)"
        }
        return label
    }
}

/// The device's transcription preferences (Settings → Preferences → Voice notes): Automatic
/// transcription, off by default and enabled only after consent, and the language, Automatic
/// by default. Kept in UserDefaults; nothing here goes on the wire.
@MainActor
@Observable
public final class VoiceTranscriptionPreferences {
    /// The preferences of this device.
    public static let shared = VoiceTranscriptionPreferences()

    /// UserDefaults key of Automatic transcription.
    static let automaticKey = "voiceNotes.automaticTranscription"
    /// UserDefaults key of when Automatic transcription was last turned on.
    static let automaticSinceKey = "voiceNotes.automaticTranscriptionSince"
    /// UserDefaults key of the language.
    static let languageKey = "voiceNotes.transcriptionLanguage"
    /// UserDefaults key of the consent to on-device transcription.
    static let consentKey = "voiceNotes.transcriptionConsent"

    /// Whether new verified received notes are transcribed without a tap.
    public private(set) var isAutomatic: Bool
    /// When Automatic transcription was last turned on: earlier notes are backlog.
    public private(set) var automaticSince: Date?
    /// The saved transcription language.
    public private(set) var language: VoiceTranscriptionLanguage
    /// Whether the person continued past the on-device explanation once.
    public private(set) var hasConsented: Bool

    @ObservationIgnored private let defaults: UserDefaults

    /// Loads the preferences from `defaults`.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isAutomatic = defaults.bool(forKey: Self.automaticKey)
        automaticSince = defaults.object(forKey: Self.automaticSinceKey) as? Date
        language = VoiceTranscriptionLanguage(storedValue: defaults.string(forKey: Self.languageKey))
        hasConsented = defaults.bool(forKey: Self.consentKey)
    }

    /// Records Continue on the explanation.
    public func recordConsent() {
        hasConsented = true
        defaults.set(true, forKey: Self.consentKey)
    }

    /// Turns Automatic transcription on (after consent) or off. Turning it on starts a new
    /// window: notes that arrived before are not transcribed. Turning it off keeps results.
    public func setAutomatic(_ enabled: Bool, now: Date = Date()) {
        isAutomatic = enabled
        defaults.set(enabled, forKey: Self.automaticKey)
        if enabled {
            automaticSince = now
            defaults.set(now, forKey: Self.automaticSinceKey)
        }
    }

    /// Changes the saved language, for future requests only.
    public func setLanguage(_ language: VoiceTranscriptionLanguage) {
        self.language = language
        defaults.set(language.storedValue, forKey: Self.languageKey)
    }
}
