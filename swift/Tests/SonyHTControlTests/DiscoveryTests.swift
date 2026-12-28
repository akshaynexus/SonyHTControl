#if canImport(Darwin) && !os(watchOS)
import XCTest
@testable import SonyHTControl

final class DiscoveryTests: XCTestCase {
    func testZeroDurationFinishesWithoutBrowsing() async throws {
        let session = speakerSession([:])
        for try await _ in SonyHTClient.discover(timeout: 0, session: session) {
            XCTFail("An empty search must not produce results")
        }
        XCTAssertTrue(SpeakerProtocol.speaker.requests.isEmpty)
    }

    @MainActor
    func testDiscoveryRequiresIdentityAndDeduplicatesAddresses() async throws {
        let session = speakerSession([
            "getInterfaceInformation": ["result": [["serverName": "Den"]]],
            "getSystemInformation": ["result": [["serialNumber": "Sony123"]]]
        ])
        let (devices, continuation) = AsyncThrowingStream<SonyHTDevice, Error>.makeStream()
        let browser = TheaterBrowser(session: session, continuation: continuation)
        let found = expectation(description: "Speaker reported")
        let reader = Task {
            var results: [SonyHTDevice] = []
            for try await device in devices {
                results.append(device)
                found.fulfill()
            }
            return results
        }
        browser.inspect("invalid")
        browser.inspect("192.0.2.1")
        browser.inspect("192.0.2.1")
        await fulfillment(of: [found], timeout: 2)
        browser.stop()
        let results = try await reader.value
        XCTAssertEqual(results.map(\.id), ["ht-sony123"])
        XCTAssertEqual(results.first?.address, "192.0.2.1:10000")
        XCTAssertEqual(SpeakerProtocol.speaker.requests.map(\.method),
                       ["getInterfaceInformation", "getSystemInformation"])
    }

    #if os(macOS)
    func testSSDPRequiresASuccessfulSonyServiceReply() {
        let status = "HTTP/1.1 200 OK\r\n"
        XCTAssertTrue(SSDP.isSonyResponse(status + "St: \(SSDP.target)\r\n\r\n"))
        XCTAssertFalse(SSDP.isSonyResponse(status + "ST: upnp:rootdevice\r\n\r\n"))
        XCTAssertFalse(SSDP.isSonyResponse(status + "\r\nST: \(SSDP.target)\r\n"))
        XCTAssertFalse(SSDP.isSonyResponse("HTTP/1.1 404 Not Found\r\nST: \(SSDP.target)\r\n"))
        XCTAssertFalse(SSDP.isSonyResponse("NOTIFY * HTTP/1.1\r\nST: \(SSDP.target)\r\n"))
    }
    #endif
}
#endif
