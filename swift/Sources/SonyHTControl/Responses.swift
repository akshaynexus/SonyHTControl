import Foundation
import CoreFoundation

typealias Object = [String: Any]

enum Limits {
    static func volume(_ value: Int) -> Int { min(100, max(0, value)) }
    static func speaker(_ value: Int) -> Int { min(12, max(0, value)) }
    static func sync(_ value: Int) -> Int { (min(300, max(0, value)) + 12) / 25 * 25 }
}

extension SonyHTState {
    // Audio responses nest the outputs in a list. System responses return a single object.
    static func powerStatus(_ power: [Any]?) -> Bool? {
        guard let status = (power?.first as? Object)?["status"] as? String else { return nil }
        return ["active": true, "standby": false, "off": false][status]
    }

    static func parse(volume: [Any]?, settings: [Any]?, poweredOn: Bool?) throws -> SonyHTState {
        var state = SonyHTState(isPoweredOn: poweredOn)
        let flags = ["off": false, "on": true]
        let outputs = volume?.first as? [Object] ?? []
        if let output = outputs.first(where: { $0["volume"] is Int }) ?? outputs.first {
            if let max = output["maxVolume"] as? Int, (1...100).contains(max) { state.maxVolume = max }
            state.volume = (output["volume"] as? Int).map(Limits.volume)
            state.isMuted = flags[output["mute"] as? String ?? ""]
        }
        guard state.volume != nil || state.isPoweredOn == false else { throw SonyHTError.volumeUnavailable }
        for item in settings?.first as? [Object] ?? [] {
            guard let target = item["target"] as? String else { continue }
            let available = item["isAvailable"] as? Bool != false
            // AirPlay can lock the entire field while the speaker still lists individual modes.
            if target == "soundField" {
                state.isSoundModeLocked = !available
                let candidates = item["candidate"] as? [Object] ?? []
                state.soundModes = SoundMode.allCases.filter { mode in
                    candidates.isEmpty || candidates.contains {
                        $0["value"] as? String == mode.rawValue && $0["isAvailable"] as? Bool != false
                    }
                }
            }
            guard available, let value = item["currentValue"] else { continue }
            let text = String(describing: value)
            switch target {
            case "subwooferLevel": state.subwooferLevel = Int(text).map(Limits.speaker)
            case "rearspeakerLevel": state.rearSpeakerLevel = Int(text).map(Limits.speaker)
            case "avSyncMs": state.avSyncMilliseconds = Int(text).map(Limits.sync)
            case "soundEnhancer": state.immersiveAE = flags[text]
            case "nightMode": state.nightMode = flags[text]
            case "voice": state.voiceMode = flags[text]
            case "soundField": state.soundMode = SoundMode(rawValue: text)
            default: break
            }
        }
        return state
    }
}

extension Playback {
    static func parse(_ item: Object, supported: [Object], host: String?) -> Playback {
        func text(_ key: String) -> String? {
            let value = (item[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        func milliseconds(_ field: String, minimum: Int) -> Int? {
            for (suffix, scale) in [("Msec", 1.0), ("Sec", 1000.0)] {
                guard let value = item[field + suffix] as? NSNumber,
                      CFGetTypeID(value) != CFBooleanGetTypeID() else { continue }
                let ms = value.doubleValue * scale
                if ms >= Double(minimum), ms <= Double(Int32.max) { return Int(ms.rounded()) }
            }
            return nil
        }
        let actions = supported.compactMap { function -> Transport? in
            guard function["isAvailable"] as? Bool == true, let name = function["function"] as? String else { return nil }
            return Transport(rawValue: name)
        }
        // Sony serves cover thumbnails on a second port on the same speaker.
        var thumbnail: URL?
        if let host, let path = (item["content"] as? Object)?["thumbnailUrl"] as? String,
           let url = URL(string: path), ["http", "https"].contains(url.scheme),
           url.host == host, url.user == nil, url.password == nil {
            thumbnail = url
        }
        return Playback(title: text("title") ?? text("programTitle"), artist: text("artist"),
                        album: text("albumName"), thumbnail: thumbnail,
                        state: (item["stateInfo"] as? Object)?["state"] as? String, actions: Set(actions),
                        durationMilliseconds: milliseconds("duration", minimum: 1),
                        positionMilliseconds: milliseconds("position", minimum: 0))
    }
}
