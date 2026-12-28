import SonyHTControl
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ClientTests: XCTestCase {
    private var requests: [SpeakerStub.Request] { SpeakerProtocol.speaker.requests }

    private func client(_ replies: [String: Object] = [:]) throws -> SonyHTClient {
        try SonyHTClient(address: "192.0.2.1", session: speakerSession(replies))
    }

    func testAddress() throws {
        XCTAssertEqual(try SonyHTClient(address: " 192.0.2.1 ").address, "192.0.2.1:10000")
        XCTAssertEqual(try SonyHTClient(address: "192.0.2.1:8080").address, "192.0.2.1:8080")
        for address in ["", "999.0.0.1", "10.0.0", "127.0.0.1/path", "127.0.0.1:0", "127.0.0.1:",
                        "127.0.0.1:65536", "127.0.0.1:80:80", "http://127.0.0.1", "user@127.0.0.1"] {
            XCTAssertThrowsError(try SonyHTClient(address: address)) {
                XCTAssertEqual($0 as? SonyHTError, .invalidAddress)
            }
        }
    }

    func testIdentifyPreservesSavedIDs() async throws {
        let interface = ["result": [["serverName": " Den ", "modelName": "HT-A9"]]]
        let speaker = try client([
            "getInterfaceInformation": interface,
            "getSystemInformation": ["result": [["wirelessMacAddr": "00:00:00:00:00:00",
                                                 "macAddr": "02:00:00:00:00:AB", "serialNumber": "123"]]]
        ])
        let device = try await speaker.identify()
        XCTAssertEqual(device.name, "Den")
        XCTAssertEqual(device.address, "192.0.2.1:10000")
        XCTAssertEqual(device.id, "ht-02:00:00:00:00:ab")
        XCTAssertEqual(requests.map(\.path), ["/sony/system", "/sony/system"])
        XCTAssertEqual(requests.map(\.version), ["1.0", "1.4"])

        let fallback = try client(["getInterfaceInformation": interface,
                                   "getSystemInformation": ["error": [12, "Unavailable"]]])
        let other = try await fallback.identify()
        XCTAssertEqual(other.id, "ht-192.0.2.1:10000")
    }

    func testReadAudioAndNowPlaying() async throws {
        let settings: [Object] = [
            ["target": "subwooferLevel", "currentValue": "19"],
            ["target": "rearspeakerLevel", "currentValue": 8],
            ["target": "nightMode", "currentValue": "on", "isAvailable": false],
            ["target": "voice", "currentValue": "off"],
            ["target": "soundEnhancer", "currentValue": "on"],
            ["target": "soundField", "currentValue": "cinemaStudio"],
            ["target": "avSyncMs", "currentValue": "133"]
        ]
        let item: Object = [
            "title": " Song ", "artist": "Artist", "albumName": " ", "stateInfo": ["state": "PLAYING"],
            "source": "extInput:usb", "content": ["thumbnailUrl": "http://192.0.2.1:58080/art"]
        ]
        let actions: [Object] = [
            ["function": "pause", "isAvailable": true], ["function": "next", "isAvailable": false],
            ["function": "prev", "isAvailable": true], ["function": "unknown", "isAvailable": true]
        ]
        let speaker = try client([
            "getPowerStatus": ["result": [["status": "active"]]],
            "getVolumeInformation": ["result": [[["volume": 32, "mute": "on", "maxVolume": 50]]]],
            "getSoundSettings": ["result": [settings]],
            "getPlayingContentInfo": ["result": [[item]]],
            "getAvailablePlaybackFunction": ["result": [[["functions": actions]]]]
        ])
        let state = try await speaker.read()
        XCTAssertEqual(state.isPoweredOn, true)
        XCTAssertEqual(state.volume, 32)
        XCTAssertEqual(state.maxVolume, 50)
        XCTAssertEqual(state.isMuted, true)
        XCTAssertEqual(state.subwooferLevel, 12)
        XCTAssertEqual(state.rearSpeakerLevel, 8)
        XCTAssertEqual(state.avSyncMilliseconds, 125)
        XCTAssertEqual(state.immersiveAE, true)
        XCTAssertEqual(state.voiceMode, false)
        XCTAssertNil(state.nightMode)
        XCTAssertEqual(state.soundMode, .cinema)
        XCTAssertEqual(state.soundModes, [.auto, .cinema, .music, .standard])
        XCTAssertFalse(state.isSoundModeLocked)
        XCTAssertEqual(state.source, "extInput:usb")
        let playback = try XCTUnwrap(state.playback)
        XCTAssertEqual(playback.title, "Song")
        XCTAssertEqual(playback.artist, "Artist")
        XCTAssertNil(playback.album)
        XCTAssertEqual(playback.thumbnail?.port, 58080)
        XCTAssertEqual(playback.actions, [.pause, .previous])
        XCTAssertEqual(playback.playPause, .pause)
        XCTAssertTrue(playback.canControl)
        XCTAssertEqual(Set(requests.map { "\($0.path) \($0.method) \($0.version)" }), [
            "/sony/audio getVolumeInformation 1.1", "/sony/audio getSoundSettings 1.1",
            "/sony/system getPowerStatus 1.1", "/sony/avContent getPlayingContentInfo 1.2",
            "/sony/avContent getAvailablePlaybackFunction 1.0"
        ])
    }

    func testLockedModesAndForeignArtwork() async throws {
        let choices: [Object] = ["auto", "cinemaStudio", "music", "standard", "unknown"].map {
            ["value": $0, "isAvailable": $0 != "music"]
        }
        let field: Object = ["target": "soundField", "isAvailable": false,
                             "currentValue": "auto", "candidate": choices]
        let item: Object = ["source": "extInput:airPlay", "stateInfo": ["state": "PAUSED_PLAYBACK"],
                            "content": ["thumbnailUrl": "http://other.example/art"]]
        let functions: [Object] = [["function": "playback", "isAvailable": true]]
        let speaker = try client([
            "getVolumeInformation": ["result": [[["volume": 59]]]],
            "getSoundSettings": ["result": [[field]]],
            "getPlayingContentInfo": ["result": [[item]]],
            "getAvailablePlaybackFunction": ["result": [[["functions": functions]]]]
        ])
        let state = try await speaker.read()
        XCTAssertEqual(state.soundModes, [.auto, .cinema, .standard])
        XCTAssertNil(state.soundMode)
        XCTAssertTrue(state.isSoundModeLocked)
        XCTAssertEqual(state.source, "extInput:airPlay")
        XCTAssertEqual(state.playback?.playPause, .play)
        XCTAssertNil(state.playback?.thumbnail)
    }

    func testStandbySkipsPlaybackAndAllowsMissingVolume() async throws {
        let speaker = try client(["getPowerStatus": ["result": [["status": "standby"]]],
                                  "getVolumeInformation": ["error": [12, "Unavailable"]]])
        let state = try await speaker.read()
        XCTAssertEqual(state.isPoweredOn, false)
        XCTAssertNil(state.volume)
        XCTAssertNil(state.playback)
        XCTAssertFalse(requests.contains { $0.path == "/sony/avContent" })
    }

    func testActiveSpeakerPreservesVolumeError() async throws {
        let speaker = try client(["getPowerStatus": ["result": [["status": "active"]]],
                                  "getVolumeInformation": ["error": [12, "Unavailable"]]])
        do {
            _ = try await speaker.read()
            XCTFail("Expected a volume error")
        } catch {
            XCTAssertEqual(error as? SonyHTError,
                           .rejected(method: "getVolumeInformation", code: 12, message: "Unavailable"))
        }
    }

    func testOptionalServicesAndMissingVolume() async throws {
        let speaker = try client(["getVolumeInformation": ["result": [[["volume": 24]]]],
                                  "getPlayingContentInfo": ["error": [15, "Unsupported"]]])
        let state = try await speaker.read()
        XCTAssertEqual(state.volume, 24)
        XCTAssertNil(state.playback)
        XCTAssertNil(state.isPoweredOn)
        do {
            _ = try await client().read()
            XCTFail("Missing volume outside standby should fail")
        } catch {
            XCTAssertEqual(error as? SonyHTError, .volumeUnavailable)
        }
    }

    func testTransportRequests() async throws {
        let speaker = try client()
        for action in [Transport.previous, .pause, .play, .next] {
            try await speaker.send(.playback(action))
        }
        XCTAssertTrue(requests.allSatisfy { $0.path == "/sony/avContent" })
        XCTAssertEqual(requests.map(\.method),
                       ["setPlayPreviousContent", "pausePlayingContent", "setPlayContent", "setPlayNextContent"])
        XCTAssertEqual(requests.map(\.version), ["1.0", "1.1", "1.2", "1.0"])
        XCTAssertEqual(requests[2].params as? [[String: Bool]], [["resume": true]])
    }

    func testAudioCommandsAndLimits() async throws {
        let speaker = try client()
        let commands: [SonyHTCommand] = [.volume(101), .mute(true), .power(false), .soundMode(.cinema),
                                       .avSyncMilliseconds(310), .subwooferLevel(-1), .rearSpeakerLevel(18),
                                       .immersiveAE(true), .nightMode(false), .voiceMode(true)]
        for command in commands { try await speaker.send(command) }
        XCTAssertEqual(requests.map(\.method), ["setAudioVolume", "setAudioMute", "setPowerStatus"]
                       + Array(repeating: "setSoundSettings", count: 7))
        for call in requests {
            XCTAssertEqual(call.path, call.method == "setPowerStatus" ? "/sony/system" : "/sony/audio")
            XCTAssertEqual(call.version, "1.1")
        }
        XCTAssertEqual(requests[0].params as? [[String: String]], [["output": "", "volume": "100"]])
        XCTAssertEqual(requests[1].params as? [[String: String]], [["output": "", "mute": "on"]])
        XCTAssertEqual(requests[2].params as? [[String: String]], [["status": "standby"]])
        let expected = [("soundField", "cinemaStudio"), ("avSyncMs", "300"), ("subwooferLevel", "0"),
                        ("rearspeakerLevel", "12"), ("soundEnhancer", "on"), ("nightMode", "off"), ("voice", "on")]
        for (call, pair) in zip(requests.dropFirst(3), expected) {
            XCTAssertEqual(call.params.first?["settings"] as? [[String: String]],
                           [["target": pair.0, "value": pair.1]])
        }
    }

    func testRejectedAndMalformedReplies() async throws {
        let speaker = try client(["setAudioMute": ["error": [7, "Locked"]], "setAudioVolume": [:]])
        do {
            try await speaker.send(.mute(false))
            XCTFail("Expected a device error")
        } catch {
            XCTAssertEqual(error as? SonyHTError, .rejected(method: "setAudioMute", code: 7, message: "Locked"))
        }
        do {
            try await speaker.send(.volume(20))
            XCTFail("Expected a missing result error")
        } catch {
            XCTAssertEqual(error as? SonyHTError, .invalidResponse("setAudioVolume"))
        }
    }

    // Optional integration check. Never send a control command to a real speaker.
    func testLiveTheaterReadOnly() async throws {
        guard let ip = ProcessInfo.processInfo.environment["SONY_AUDIO_TEST_IP"] else {
            throw XCTSkip("Set SONY_AUDIO_TEST_IP to check a local theater.")
        }
        let client = try SonyHTClient(address: ip)
        let device = try await client.identify()
        XCTAssertFalse(device.name.isEmpty)
        let state = try await client.read()
        XCTAssertTrue(state.volume != nil || state.isPoweredOn == false)
    }
}
