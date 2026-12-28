import XCTest
@testable import SonyHTControl

final class NotificationTests: XCTestCase {
    func testSubscriptionUsesAdvertisedVersionsForThisServiceOnly() throws {
        let power = ["name": "notifyPowerStatus", "version": "1.0"]
        let settings = ["name": "notifySettingsUpdate", "version": "1.1"]
        let volume = ["name": "notifyVolumeInformation", "version": "1.0"]
        let packet: Object = ["result": [[
            "enabled": [power],
            "disabled": [settings, power, volume, ["name": "unknown", "version": "1.0"]]
        ]]]
        let enabled = NotificationService.system.subscription(from: packet)
        XCTAssertEqual(enabled, [power, settings])
        XCTAssertEqual(NotificationService.audio.subscription(from: packet), [volume])
        XCTAssertTrue(NotificationService.avContent.subscription(from: packet).isEmpty)
        XCTAssertTrue(NotificationService.system.subscription(from: ["result": []]).isEmpty)

        let message = try NotificationService.request(id: 2, enabled: enabled)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(message.utf8)) as? Object)
        XCTAssertEqual(json["id"] as? Int, 2)
        XCTAssertEqual(json["method"] as? String, "switchNotifications")
        XCTAssertEqual(json["version"] as? String, "1.0")
        let params = try XCTUnwrap((json["params"] as? [Object])?.first)
        XCTAssertEqual(params["enabled"] as? [[String: String]], [power, settings])
        XCTAssertEqual(params["disabled"] as? [[String: String]], [])
    }

    private static func volume(_ level: Int) -> [String: Object] {
        ["getVolumeInformation": ["result": [[["volume": level]]]]]
    }

    func testPushRefreshesSnapshotAndCancellationStopsListener() async throws {
        let client = try SonyHTClient(address: "192.0.2.1", session: speakerSession(Self.volume(12)))
        let (events, sender) = AsyncStream<SonyHTNotification>.makeStream()
        let changed = expectation(description: "Received updated state before the periodic poll")
        let stopped = expectation(description: "Listener cancelled")
        sender.onTermination = { _ in stopped.fulfill() }
        let reader = Task {
            var levels: [Int] = []
            for try await state in client.snapshots(on: events, pollInterval: 60) {
                if let level = state.volume { levels.append(level) }
                if levels.count == 1 {
                    SpeakerProtocol.speaker.reset(replies: Self.volume(24))
                    sender.yield(.volume)
                } else {
                    changed.fulfill()
                }
            }
            return levels
        }
        await fulfillment(of: [changed], timeout: 2)
        reader.cancel()
        let levels = try await reader.value
        XCTAssertEqual(levels, [12, 24])
        await fulfillment(of: [stopped], timeout: 2)
    }

    func testPollingContinuesWithoutPushAndPropagatesFailedReads() async throws {
        let client = try SonyHTClient(address: "192.0.2.1", session: speakerSession(Self.volume(7)))
        let events = AsyncStream<SonyHTNotification> { $0.finish() }
        var iterator = client.snapshots(on: events, pollInterval: 0.1).makeAsyncIterator()
        let first = try await iterator.next()
        XCTAssertEqual(first?.volume, 7)
        SpeakerProtocol.speaker.reset(replies: Self.volume(17))
        let next = try await iterator.next()
        XCTAssertEqual(next?.volume, 17)
        SpeakerProtocol.speaker.reset(replies: [:])
        do {
            _ = try await iterator.next()
            XCTFail("Expected the snapshot stream to report the failed read")
        } catch {
            XCTAssertEqual(error as? SonyHTError, .volumeUnavailable)
        }
    }
}
