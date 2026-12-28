#if os(macOS)
import Foundation
import SonyHTControl

/// Opt in only on the Mac running Music. Requires permission to automate Music.
public struct MusicAirPlaySender: AirPlaySender {
    public init() {}

    public func timing(for device: SonyHTDevice) async throws -> PlaybackTiming? {
        let reply = try await request(device, "timing").split(separator: "|")
        guard reply.count == 2, let duration = Int(reply[0]), let position = Int(reply[1]),
              duration > 0, position >= 0 else { return nil }
        return PlaybackTiming(durationMilliseconds: duration, positionMilliseconds: position)
    }

    public func play(on device: SonyHTDevice) async throws -> Bool {
        try await request(device, "play") == "ok"
    }

    public func seek(toMilliseconds position: Int, on device: SonyHTDevice) async throws -> Bool {
        try await request(device, "seek", position) == "ok"
    }

    private func request(_ device: SonyHTDevice, _ action: String, _ ms: Int = 0) async throws -> String {
        guard device.id.hasPrefix("ht-"), let script = Bundle.module.url(forResource: "Music", withExtension: "applescript")
        else { return "offline" }
        let address = String(device.id.dropFirst(3))
        guard address.range(of: "^[0-9a-f]{2}(:[0-9a-f]{2}){5}$", options: .regularExpression) != nil
        else { return "offline" }
        try Task.checkCancellation()
        return try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = [script.path, address, action, String(ms)]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard process.terminationStatus == 0, value != "failed" else { throw SonyHTError.senderUnavailable }
            if value == "range" { throw SonyHTError.invalidPosition }
            return value
        }.value
    }
}
#endif
