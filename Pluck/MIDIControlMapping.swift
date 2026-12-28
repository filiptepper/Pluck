import Foundation

/// Actions on Pluck itself that can be mapped to incoming MIDI messages via MIDI Learn.
public enum PluckMIDIAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case mute
    case inputMute
    case fullScreenHelix
    case toggleEngine
    case bypassPlugin

    public var id: String { rawValue }

    /// Compact non-zero tag stored in `MIDIRawEvent` so CoreMIDI callbacks perform zero allocations.
    public var rawTag: UInt8 {
        switch self {
        case .mute: return 1
        case .fullScreenHelix: return 2
        case .toggleEngine: return 3
        case .bypassPlugin: return 4
        case .inputMute: return 5
        }
    }

    public init?(rawTag: UInt8) {
        switch rawTag {
        case 1: self = .mute
        case 2: self = .fullScreenHelix
        case 3: self = .toggleEngine
        case 4: self = .bypassPlugin
        case 5: self = .inputMute
        default: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .mute: return "Output Mute"
        case .inputMute: return "Input Mute"
        case .fullScreenHelix: return "Full-Screen Helix"
        case .toggleEngine: return "Start / Stop Engine"
        case .bypassPlugin: return "Bypass Plugin"
        }
    }

    public var shortLogLabel: String {
        switch self {
        case .mute: return "Out Mute"
        case .inputMute: return "In Mute"
        case .fullScreenHelix: return "Full Screen"
        case .toggleEngine: return "Engine"
        case .bypassPlugin: return "Bypass"
        }
    }

    public var helpText: String {
        switch self {
        case .mute:
            return "Click-free post-Helix output mute toggle (keeps audio engine and Helix MIDI running)."
        case .inputMute:
            return "Click-free pre-Helix input mute toggle (keeps Helix DSP running so reverb and delay tails ring out)."
        case .fullScreenHelix:
            return "Toggles native macOS Full Screen and hides the sidebar together (restores sidebar state on exit)."
        case .toggleEngine:
            return "Starts or stops the audio engine (works even while the engine is stopped)."
        case .bypassPlugin:
            return "Bypasses plugin DSP processing so dry guitar signal passes through."
        }
    }
}

/// Supported MIDI message types for Pluck Control MIDI Learn bindings.
public enum MIDIMappingKind: String, Codable, Hashable, Sendable {
    case controlChange
    case note
    case programChange
}

/// How a matched CC or Note message drives its mapped Pluck action.
public enum MIDITriggerMode: String, CaseIterable, Codable, Hashable, Sendable {
    /// Triggers on any CC value `0...127` (handles `CC = 0` pedals like FootCtrlPlus/Chocolate,
    /// `CC = 127` single-shot pedals, and alternating `127/0` latching switches) or Note On.
    case toggle
    /// Triggers only on `CC ≥ 64` (ignores momentary `0` releases).
    case toggleHigh
    /// Tracks `CC ≥ 64` / Note On as ON and `CC < 64` / Note Off as OFF.
    case follow

    public static func modes(for kind: MIDIMappingKind) -> [MIDITriggerMode] {
        switch kind {
        case .controlChange:
            return [.toggle, .toggleHigh, .follow]
        case .note:
            return [.toggle, .follow]
        case .programChange:
            return [.toggle]
        }
    }

    public func label(for kind: MIDIMappingKind) -> String {
        switch self {
        case .toggle:
            return "Toggle"
        case .toggleHigh:
            return "Press ≥ 64"
        case .follow:
            return kind == .note ? "Hold" : "Follow"
        }
    }
}

/// Real-time evaluated intent emitted by `MIDISink` when a Pluck Control mapping matches.
public enum MIDITriggerIntent: UInt8, Equatable, Sendable {
    case none = 0
    case toggle = 1
    case setOn = 2
    case setOff = 3
}

/// Persistent mapping from a single MIDI 1.0 Channel Voice source (`channel + kind + number`)
/// to a `PluckMIDIAction`.
public struct MIDIControlBinding: Equatable, Hashable, Codable, Sendable {
    public let channel: Int
    public let kind: MIDIMappingKind
    public let number: UInt8
    public var triggerMode: MIDITriggerMode
    public var passThroughToHelix: Bool

    public init(
        channel: Int,
        kind: MIDIMappingKind,
        number: UInt8,
        triggerMode: MIDITriggerMode = .toggle,
        passThroughToHelix: Bool = false
    ) {
        self.channel = max(1, min(16, channel))
        self.kind = kind
        self.number = number & 0x7F
        self.triggerMode = triggerMode
        self.passThroughToHelix = passThroughToHelix
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let channel = try container.decode(Int.self, forKey: .channel)
        let kind = try container.decode(MIDIMappingKind.self, forKey: .kind)
        let number = try container.decode(UInt8.self, forKey: .number)
        let triggerMode = try container.decode(MIDITriggerMode.self, forKey: .triggerMode)
        let passThroughToHelix = try container.decode(Bool.self, forKey: .passThroughToHelix)
        self.init(
            channel: channel,
            kind: kind,
            number: number,
            triggerMode: triggerMode,
            passThroughToHelix: passThroughToHelix
        )
    }

    /// Returns `true` when both bindings respond to the exact same channel, kind, and number.
    public func sameMessageSource(as other: MIDIControlBinding) -> Bool {
        channel == other.channel && kind == other.kind && number == other.number
    }

    /// Captures a learnable binding from a press/trigger message. Accepts any CC value `0...127`
    /// (so single-shot `CC = 0` controllers like FootCtrlPlus / M-VAVE Chocolate can be learned),
    /// Note On with velocity `> 0`, and Program Change.
    public static func fromLearnCandidate(_ message: MIDIMessage) -> MIDIControlBinding? {
        switch message.statusType {
        case 0xB0:
            return MIDIControlBinding(
                channel: message.channel,
                kind: .controlChange,
                number: message.data1,
                triggerMode: .toggle,
                passThroughToHelix: false
            )
        case 0x90:
            guard message.data2 > 0 else { return nil }
            return MIDIControlBinding(
                channel: message.channel,
                kind: .note,
                number: message.data1,
                triggerMode: .toggle,
                passThroughToHelix: false
            )
        case 0xC0:
            return MIDIControlBinding(
                channel: message.channel,
                kind: .programChange,
                number: message.data1,
                triggerMode: .toggle,
                passThroughToHelix: false
            )
        default:
            return nil
        }
    }

    /// Returns `true` if `message` originates from this binding's channel, type, and number.
    public func matches(_ message: MIDIMessage) -> Bool {
        guard message.channel == channel else { return false }
        switch kind {
        case .controlChange:
            return message.statusType == 0xB0 && message.data1 == number
        case .note:
            return (message.statusType == 0x90 || message.statusType == 0x80) && message.data1 == number
        case .programChange:
            return message.statusType == 0xC0 && message.data1 == number
        }
    }

    /// Evaluates what action intent (if any) `message` should trigger for this binding.
    public func evaluate(_ message: MIDIMessage) -> MIDITriggerIntent {
        guard matches(message) else { return .none }
        switch kind {
        case .programChange:
            return .toggle
        case .controlChange:
            switch triggerMode {
            case .toggle:
                return .toggle
            case .toggleHigh:
                return message.data2 >= 64 ? .toggle : .none
            case .follow:
                return message.data2 >= 64 ? .setOn : .setOff
            }
        case .note:
            let isNoteOn = (message.statusType == 0x90 && message.data2 > 0)
            switch triggerMode {
            case .toggle, .toggleHigh:
                return isNoteOn ? .toggle : .none
            case .follow:
                return isNoteOn ? .setOn : .setOff
            }
        }
    }

    /// Out-of-the-box Pluck Control defaults using MIDI 1.0 Undefined CCs (`102–106` on Ch 1),
    /// avoiding all Line 6 Helix Native / Stadium and General MIDI reserved controllers.
    public static let defaultMappings: [PluckMIDIAction: MIDIControlBinding] = [
        .mute: MIDIControlBinding(channel: 1, kind: .controlChange, number: 102, triggerMode: .toggle, passThroughToHelix: false),
        .inputMute: MIDIControlBinding(channel: 1, kind: .controlChange, number: 106, triggerMode: .toggle, passThroughToHelix: false),
        .fullScreenHelix: MIDIControlBinding(channel: 1, kind: .controlChange, number: 103, triggerMode: .toggle, passThroughToHelix: false),
        .toggleEngine: MIDIControlBinding(channel: 1, kind: .controlChange, number: 104, triggerMode: .toggle, passThroughToHelix: false),
        .bypassPlugin: MIDIControlBinding(channel: 1, kind: .controlChange, number: 105, triggerMode: .toggle, passThroughToHelix: false)
    ]

    /// Human-readable binding summary (e.g., `"Ch 1 · CC 20"`, `"Ch 1 · Note C4"`, `"Ch 1 · PC 4"`).
    public var displayLabel: String {
        switch kind {
        case .controlChange:
            return "Ch \(channel) · CC \(number)"
        case .note:
            return "Ch \(channel) · Note \(MIDIMessage.noteName(number))"
        case .programChange:
            return "Ch \(channel) · PC \(number)"
        }
    }
}
