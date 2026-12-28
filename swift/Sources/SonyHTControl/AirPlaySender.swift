import Foundation

/// A sender must verify that its only active output is the given device.
/// Return nil/false when the session does not match. Throw if a matched command failed.
public protocol AirPlaySender: Sendable {
    func timing(for device: SonyHTDevice) async throws -> PlaybackTiming?
    func play(on device: SonyHTDevice) async throws -> Bool
    func seek(toMilliseconds position: Int, on device: SonyHTDevice) async throws -> Bool
}

public struct PlaybackTiming: Sendable, Equatable {
    public let durationMilliseconds: Int
    public let positionMilliseconds: Int

    public init(durationMilliseconds: Int, positionMilliseconds: Int) {
        self.durationMilliseconds = durationMilliseconds
        self.positionMilliseconds = positionMilliseconds
    }
}
