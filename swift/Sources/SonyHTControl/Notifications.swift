import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// An indication to re-read the speaker. Sony can send partial or zone-specific values.
public enum SonyHTNotification: String, Sendable {
    case volume = "notifyVolumeInformation"
    case power = "notifyPowerStatus"
    case settings = "notifySettingsUpdate"
    case nowPlaying = "notifyPlayingContentInfo"
    case playbackActions = "notifyAvailablePlaybackFunction"
}

extension SonyHTClient {
    /// Subscribe to the change notifications the speaker offers. Use updates() for
    /// full snapshots and polling on devices with limited or no notification support.
    public func notifications() -> AsyncStream<SonyHTNotification> {
        AsyncStream(bufferingPolicy: .bufferingNewest(16)) { continuation in
            let task = Task {
                await withTaskGroup(of: Void.self) { group in
                    for service in NotificationService.allCases {
                        group.addTask {
                            await service.listen(baseURL: baseURL, session: session, continuation: continuation)
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Yield the initial state and changed snapshots. A failed read ends the stream.
    /// Polling remains active for settings that don't generate events. The interval
    /// is in seconds, with a minimum of 0.1 and a default of 5 for invalid values.
    public func updates(pollInterval: TimeInterval = 5) -> AsyncThrowingStream<SonyHTState, Error> {
        snapshots(on: notifications(), pollInterval: pollInterval)
    }

    func snapshots(on notifications: AsyncStream<SonyHTNotification>, pollInterval: TimeInterval)
        -> AsyncThrowingStream<SonyHTState, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            // Only one read at a time. Multiple changes during a read need one follow-up.
            let (requests, trigger) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let reader = Task {
                let push = Task {
                    for await _ in notifications {
                        trigger.yield()
                    }
                }
                let timer = Task {
                    let interval = pollInterval.isFinite && pollInterval > 0 ? pollInterval : 5
                    let nanos = UInt64(min(max(interval, 0.1) * 1e9, Double(UInt64.max).nextDown))
                    while !Task.isCancelled {
                        try await Task.sleep(nanoseconds: nanos)
                        trigger.yield()
                    }
                }
                defer {
                    timer.cancel()
                    push.cancel()
                    trigger.finish()
                }
                trigger.yield()
                var previous: SonyHTState?
                do {
                    for await _ in requests {
                        if previous != nil { try await Task.sleep(nanoseconds: 100_000_000) }
                        let state = try await read()
                        if state != previous { continuation.yield(state) }
                        previous = state
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reader.cancel() }
        }
    }
}

// Each Sony service has its own WebSocket and independently supported event versions.
enum NotificationService: String, CaseIterable, Sendable {
    case audio, system, avContent

    private var events: Set<SonyHTNotification> {
        switch self {
        case .audio: [.volume]
        case .system: [.power, .settings]
        case .avContent: [.nowPlaying, .playbackActions]
        }
    }

    func listen(baseURL: URL, session: URLSession, continuation: AsyncStream<SonyHTNotification>.Continuation) async {
        var components = URLComponents(url: baseURL.appendingPathComponent(rawValue), resolvingAgainstBaseURL: false)
        components?.scheme = "ws"
        guard let url = components?.url else { return }
        var retry: UInt64 = 5
        while !Task.isCancelled {
            let socket = session.webSocketTask(with: URLRequest(url: url, timeoutInterval: 10))
            do {
                try await withTaskCancellationHandler {
                    socket.resume()
                    defer { socket.cancel(with: .goingAway, reason: nil) }
                    // Query with empty lists before enabling only the advertised versions.
                    try await socket.send(.string(try Self.request(id: 1, enabled: [])))
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        let data: Data
                        switch message {
                        case .data(let bytes): data = bytes
                        case .string(let string): data = Data(string.utf8)
                        @unknown default: continue
                        }
                        guard let packet = try? JSONSerialization.jsonObject(with: data) as? Object else { continue }
                        if packet["error"] != nil { return }
                        if let method = packet["method"] as? String, let event = SonyHTNotification(rawValue: method),
                           events.contains(event) {
                            continuation.yield(event)
                        } else if packet["id"] as? Int == 1 {
                            let supported = subscription(from: packet)
                            guard !supported.isEmpty else { return }
                            try await socket.send(.string(try Self.request(id: 2, enabled: supported)))
                        } else if packet["id"] as? Int == 2 {
                            retry = 5
                        }
                    }
                } onCancel: {
                    socket.cancel(with: .goingAway, reason: nil)
                }
                return
            } catch {
                // A refused upgrade usually means this service only supports HTTP.
                if (error as? URLError)?.code == .badServerResponse { return }
                do { try await Task.sleep(nanoseconds: retry * 1_000_000_000) } catch { return }
                retry = min(retry * 2, 60)
            }
        }
    }

    func subscription(from packet: Object) -> [[String: String]] {
        guard let status = (packet["result"] as? [Object])?.first else { return [] }
        let offered = (status["enabled"] as? [Object] ?? []) + (status["disabled"] as? [Object] ?? [])
        var seen = Set<String>()
        return offered.compactMap { entry in
            guard let name = entry["name"] as? String, let event = SonyHTNotification(rawValue: name),
                  events.contains(event), let version = entry["version"] as? String, !version.isEmpty,
                  seen.insert(name).inserted else { return nil }
            return ["name": name, "version": version]
        }
    }

    static func request(id: Int, enabled: [[String: String]]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: [
            "method": "switchNotifications", "version": "1.0", "id": id,
            "params": [["enabled": enabled, "disabled": []]]
        ])
        return String(decoding: data, as: UTF8.self)
    }
}
