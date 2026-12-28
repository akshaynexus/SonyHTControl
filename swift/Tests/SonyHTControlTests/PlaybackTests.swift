import SonyHTControl
import XCTest

private actor Sender: AirPlaySender {
    var commands: [String] = []
    func timing(for device: SonyHTDevice) async throws -> PlaybackTiming? {
        PlaybackTiming(durationMilliseconds: 90000, positionMilliseconds: 2450)
    }
    func play(on device: SonyHTDevice) async throws -> Bool {
        commands.append("play " + device.id)
        return true
    }
    func seek(toMilliseconds position: Int, on device: SonyHTDevice) async throws -> Bool {
        commands.append("seek \(position)")
        return true
    }
}

final class PlaybackTests: XCTestCase {
    func testTimelineAndFunctions() async throws {
        let functions = ["stop", "fwdScan", "bwdScan"].map { ["function": $0, "isAvailable": true] as Object }
        func read(_ item: Object) async throws -> Playback? {
            let speaker = try SonyHTClient(address: "192.0.2.1", session: speakerSession([
                "getVolumeInformation": ["result": [[["volume": 18]]]],
                "getPlayingContentInfo": ["result": [[item]]],
                "getAvailablePlaybackFunction": ["result": [[["functions": functions]]]],
            ]))
            return try await speaker.read().playback
        }
        let duration = try await read(["durationSec": 124.25, "positionMsec": 0, "positionSec": 22])
        XCTAssertEqual(duration?.durationMilliseconds, 124250)
        XCTAssertEqual(duration?.positionMilliseconds, 0)
        XCTAssertEqual(duration?.actions, [.stop, .scanForward, .scanBackward])
        let position = try await read(["durationMsec": 40500, "positionSec": 12.345])
        XCTAssertEqual(position?.durationMilliseconds, 40500)
        XCTAssertEqual(position?.positionMilliseconds, 12345)
        let missing = try await read(["durationMsec": 0, "positionMsec": -1, "positionSec": true])
        XCTAssertNil(missing?.durationMilliseconds)
        XCTAssertNil(missing?.positionMilliseconds)
    }

    func testSeekStopAndScans() async throws {
        let speaker = try SonyHTClient(address: "192.0.2.1", session: speakerSession([:]))
        try await speaker.send(.seek(milliseconds: 12345))
        try await speaker.send(.playback(.stop))
        try await speaker.send(.playback(.scanForward))
        try await speaker.send(.playback(.scanBackward))
        for ms in [-1, Int.max] {
            do {
                try await speaker.send(.seek(milliseconds: ms))
                XCTFail("Invalid position")
            } catch { XCTAssertEqual(error as? SonyHTError, .invalidPosition) }
        }
        let requests = SpeakerProtocol.speaker.requests
        XCTAssertEqual(requests.map(\.method), ["setPlayContent", "stopPlayingContent", "scanPlayingContent", "scanPlayingContent"])
        XCTAssertEqual(requests.map(\.version), ["1.2", "1.1", "1.0", "1.0"])
        XCTAssertTrue(requests.allSatisfy { $0.path == "/sony/avContent" })
        XCTAssertEqual(requests[0].params[0]["positionMsec"] as? Int, 12345)
        XCTAssertEqual(requests.compactMap { $0.params[0]["direction"] as? String }, ["fwd", "bwd"])
    }

    func testAirPlaySenderIsOptionalAndSonyHasPriority() async throws {
        let sender = Sender()
        var replies: [String: Object] = [
            "getInterfaceInformation": ["result": [["modelName": "HT-A9"]]],
            "getSystemInformation": ["result": [["serialNumber": "TEST"]]],
            "getVolumeInformation": ["result": [[["volume": 18]]]],
            "getPlayingContentInfo": ["result": [[["source": "extInput:airPlay"]]]],
        ]
        let speaker = try SonyHTClient(address: "192.0.2.1", session: speakerSession(replies), airPlaySender: sender)
        try await speaker.send(.playback(.play))
        try await speaker.send(.seek(milliseconds: 0))
        let untouched = await sender.commands
        XCTAssertTrue(untouched.isEmpty)
        XCTAssertEqual(SpeakerProtocol.speaker.requests.count, 2)
        let track = try await speaker.read().playback
        XCTAssertEqual(track?.positionMilliseconds, 2450)
        XCTAssertEqual(track?.durationMilliseconds, 90000)

        replies["setPlayContent"] = ["error": [3, "Illegal Argument"]]
        SpeakerProtocol.speaker.reset(replies: replies)
        try await speaker.send(.playback(.play))
        try await speaker.send(.seek(milliseconds: 900))
        replies["getPlayingContentInfo"] = ["result": [[["source": "extInput:hdmi"]]]]
        SpeakerProtocol.speaker.reset(replies: replies)
        do {
            try await speaker.send(.playback(.play))
            XCTFail("Must preserve the original error on HDMI")
        } catch {
            XCTAssertEqual(error as? SonyHTError, .rejected(method: "setPlayContent", code: 3, message: "Illegal Argument"))
        }
        let commands = await sender.commands
        XCTAssertEqual(commands, ["play ht-test", "seek 900"])
    }
}
