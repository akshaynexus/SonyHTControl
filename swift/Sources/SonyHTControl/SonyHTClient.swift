import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A Sony Audio Control (SongPal) client for one home theater on the local network.
public struct SonyHTClient: Sendable {
    /// The speaker's IPv4 address and port.
    public let address: String
    let baseURL: URL
    let session: URLSession
    private let airPlaySender: (any AirPlaySender)?

    /// Accepts an IPv4 address, optionally followed by a port. The default port is 10000.
    public init(address: String, session: URLSession = .shared, airPlaySender: (any AirPlaySender)? = nil) throws {
        let parts = address.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard let host = parts.first, parts.count <= 2 else { throw SonyHTError.invalidAddress }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets.allSatisfy({ part in
            UInt8(part).map { String($0) == part } == true
        }), let port = UInt16(parts.count == 2 ? parts[1] : "10000"), port > 0,
            let url = URL(string: "http://\(host):\(port)/sony/") else {
            throw SonyHTError.invalidAddress
        }
        self.address = "\(host):\(port)"
        self.baseURL = url
        self.session = session
        self.airPlaySender = airPlaySender
    }

    /// Read the speaker name and identity without changing its settings.
    public func identify() async throws -> SonyHTDevice {
        let info = try await call("getInterfaceInformation", service: "system", version: "1.0").first as? Object
        let details = try? await call("getSystemInformation", service: "system", version: "1.4").first as? Object
        try Task.checkCancellation()
        func first(_ candidates: [Any?]) -> String? {
            candidates.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0 != "00:00:00:00:00:00" }
        }
        guard let name = first([info?["serverName"], info?["modelName"], details?["model"], info?["productName"]]) else {
            throw SonyHTError.unrecognizedDevice
        }
        let id = first([details?["wirelessMacAddr"], details?["macAddr"], details?["serialNumber"]]) ?? address
        return SonyHTDevice(id: "ht-" + id.lowercased(), name: name, address: address)
    }

    /// Read power, audio settings and the playback information available for this input.
    public func read() async throws -> SonyHTState {
        async let settings = try? call("getSoundSettings", [[:]])
        async let levels = call("getVolumeInformation", [[:]])
        let power = try? await call("getPowerStatus", service: "system")
        let poweredOn = SonyHTState.powerStatus(power)
        // A sleeping speaker can reject volume requests. Otherwise preserve the original error.
        let volume: [Any]?
        if poweredOn == false { volume = try? await levels }
        else { volume = try await levels }
        var state = try await SonyHTState.parse(volume: volume, settings: settings, poweredOn: poweredOn)
        try Task.checkCancellation()
        // Some inputs expose audio settings but no playback service.
        guard state.isPoweredOn != false else { return state }
        async let info = try? call("getPlayingContentInfo", [[:]], service: "avContent", version: "1.2")
        async let functions = try? call("getAvailablePlaybackFunction", [[:]], service: "avContent", version: "1.0")
        if let item = (await info?.first as? [Object])?.first {
            state.source = item["source"] as? String
            let supported = (await functions?.first as? [Object])?.first?["functions"] as? [Object] ?? []
            var playback = Playback.parse(item, supported: supported, host: baseURL.host)
            if state.source == "extInput:airPlay", let airPlaySender,
               playback.durationMilliseconds == nil || playback.positionMilliseconds == nil,
               let timing = try? await airPlaySender.timing(for: identify()) {
                playback.durationMilliseconds = playback.durationMilliseconds ?? timing.durationMilliseconds
                playback.positionMilliseconds = playback.positionMilliseconds ?? timing.positionMilliseconds
            }
            state.playback = playback
        }
        try Task.checkCancellation()
        return state
    }

    /// Send one command. Check the latest state for input-specific availability.
    public func send(_ command: SonyHTCommand) async throws {
        func flag(_ enabled: Bool) -> String { enabled ? "on" : "off" }
        func setting(_ target: String, _ value: String) async throws {
            try await call("setSoundSettings", [["settings": [["target": target, "value": value]]]])
        }
        switch command {
        case .power(let on):
            try await call("setPowerStatus", [["status": on ? "active" : "standby"]], service: "system")
        case .volume(let level):
            try await call("setAudioVolume", [["output": "", "volume": String(Limits.volume(level))]])
        case .mute(let muted):
            try await call("setAudioMute", [["output": "", "mute": flag(muted)]])
        case .subwooferLevel(let level): try await setting("subwooferLevel", String(Limits.speaker(level)))
        case .rearSpeakerLevel(let level): try await setting("rearspeakerLevel", String(Limits.speaker(level)))
        case .avSyncMilliseconds(let ms): try await setting("avSyncMs", String(Limits.sync(ms)))
        case .immersiveAE(let on): try await setting("soundEnhancer", flag(on))
        case .nightMode(let on): try await setting("nightMode", flag(on))
        case .voiceMode(let on): try await setting("voice", flag(on))
        case .soundMode(let mode): try await setting("soundField", mode.rawValue)
        case .playback(.previous):
            try await call("setPlayPreviousContent", [[:]], service: "avContent", version: "1.0")
        case .playback(.next):
            try await call("setPlayNextContent", [[:]], service: "avContent", version: "1.0")
        case .playback(.pause):
            try await call("pausePlayingContent", [[:]], service: "avContent", version: "1.1")
        case .playback(.stop):
            try await call("stopPlayingContent", [[:]], service: "avContent", version: "1.1")
        case .playback(.scanForward), .playback(.scanBackward):
            try await call("scanPlayingContent", [["direction": command == .playback(.scanForward) ? "fwd" : "bwd"]],
                           service: "avContent", version: "1.0")
        case .playback(.play):
            try await setPlayContent(position: nil)
        case .seek(let ms):
            guard ms >= 0, ms <= Int32.max else { throw SonyHTError.invalidPosition }
            try await setPlayContent(position: ms)
        }
    }

    private func setPlayContent(position: Int?) async throws {
        let params: Object = position.map { ["positionMsec": $0] } ?? ["resume": true]
        do {
            try await call("setPlayContent", [params], service: "avContent", version: "1.2")
        } catch let error as SonyHTError {
            // Only an explicit argument rejection is safe to retry through the sender.
            guard case .rejected(_, 3, _) = error, let airPlaySender,
                  let device = try await airPlayDevice() else { throw error }
            let handled: Bool
            if let position {
                handled = try await airPlaySender.seek(toMilliseconds: position, on: device)
            } else {
                handled = try await airPlaySender.play(on: device)
            }
            if !handled { throw error }
        }
    }

    private func airPlayDevice() async throws -> SonyHTDevice? {
        let item = try await call("getPlayingContentInfo", [[:]], service: "avContent", version: "1.2").first as? [Object]
        guard item?.first?["source"] as? String == "extInput:airPlay" else { return nil }
        return try await identify()
    }

    @discardableResult
    private func call(_ method: String, _ params: [Object] = [], service: String = "audio",
                      version: String = "1.1") async throws -> [Any] {
        var request = URLRequest(url: baseURL.appendingPathComponent(service), timeoutInterval: 3.5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "method": method, "params": params, "id": 1, "version": version
        ])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SonyHTError.invalidResponse(method) }
        guard (200..<300).contains(http.statusCode) else { throw SonyHTError.httpStatus(http.statusCode) }
        guard let body = try? JSONSerialization.jsonObject(with: data) as? Object else {
            throw SonyHTError.invalidResponse(method)
        }
        if let error = body["error"] as? [Any] {
            throw SonyHTError.rejected(method: method, code: error.first as? Int, message: error.last as? String)
        }
        guard let result = body["result"] as? [Any] else { throw SonyHTError.invalidResponse(method) }
        return result
    }
}

public enum SonyHTError: LocalizedError, Equatable {
    case invalidAddress
    case invalidPosition
    case senderUnavailable
    case discoveryUnavailable
    case unrecognizedDevice
    case volumeUnavailable
    case httpStatus(Int)
    case invalidResponse(String)
    case rejected(method: String, code: Int?, message: String?)

    public var errorDescription: String? {
        switch self {
        case .invalidPosition: "Choose a position within the current track."
        case .senderUnavailable: "Could not control this AirPlay session. Check Music and Automation permissions."
        case .invalidAddress: "Enter an IPv4 address with an optional port from 1 to 65535."
        case .discoveryUnavailable: "Discovery unavailable. Check Local Network access."
        case .unrecognizedDevice: "No Sony sound system found at this address."
        case .volumeUnavailable: "Cannot read volume. Check the network and Sony IP control settings."
        case .httpStatus(let status): "Sony Audio Control returned HTTP \(status)."
        case .invalidResponse(let method): "Invalid Sony response for \(method)."
        case .rejected(let method, _, let message): "\(method) failed. \(message ?? "The speaker rejected the request.")"
        }
    }
}
