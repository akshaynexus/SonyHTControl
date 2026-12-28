import Foundation

/// The identity returned by a speaker. The address is used as a fallback
/// when neither a hardware address nor a serial number is available.
public struct SonyHTDevice: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let address: String
}

public enum SoundMode: String, CaseIterable, Sendable {
    case auto, cinema = "cinemaStudio", music, standard
}

public enum Transport: String, Sendable {
    case previous = "prev", next, play = "playback", pause, stop
    case scanForward = "fwdScan", scanBackward = "bwdScan"
}

/// An absolute setting or playback action. The client clamps numeric settings
/// to the ranges below before transmission.
public enum SonyHTCommand: Equatable, Sendable {
    case power(Bool)
    /// 0...100. Respect the speaker's reported maximum when it is lower.
    case volume(Int)
    case mute(Bool)
    /// 0...12.
    case subwooferLevel(Int)
    /// 0...12.
    case rearSpeakerLevel(Int)
    /// 0...300, rounded to the nearest 25 ms.
    case avSyncMilliseconds(Int)
    case immersiveAE(Bool)
    case nightMode(Bool)
    case voiceMode(Bool)
    case soundMode(SoundMode)
    case playback(Transport)
    /// Absolute time in milliseconds. Use the current source’s timeline, if available.
    case seek(milliseconds: Int)
}

/// A snapshot of the current input. An unavailable setting has a nil value.
public struct SonyHTState: Equatable, Sendable {
    public internal(set) var isPoweredOn: Bool?
    public internal(set) var volume: Int?
    public internal(set) var maxVolume = 100
    public internal(set) var isMuted: Bool?
    public internal(set) var subwooferLevel: Int?
    public internal(set) var rearSpeakerLevel: Int?
    public internal(set) var avSyncMilliseconds: Int?
    public internal(set) var immersiveAE: Bool?
    public internal(set) var nightMode: Bool?
    public internal(set) var voiceMode: Bool?
    public internal(set) var soundMode: SoundMode?
    /// The speaker may advertise modes even when the current input locks them.
    public internal(set) var soundModes: [SoundMode] = []
    public internal(set) var isSoundModeLocked = false
    public internal(set) var source: String?
    public internal(set) var playback: Playback?
}

public struct Playback: Equatable, Sendable {
    public let title: String?
    public let artist: String?
    public let album: String?
    /// An HTTP(S) URL on the speaker's host, possibly on a different port.
    public let thumbnail: URL?
    public let state: String?
    public let actions: Set<Transport>
    public internal(set) var durationMilliseconds: Int?
    public internal(set) var positionMilliseconds: Int?

    /// The action corresponding to the current state. Check actions for availability.
    public var playPause: Transport? {
        switch state {
        case "PLAYING": .pause
        case "PAUSED", "PAUSED_PLAYBACK": .play
        default: nil
        }
    }

    public var canControl: Bool {
        actions.contains(.previous) || actions.contains(.next) || playPause.map(actions.contains) == true
    }
}
