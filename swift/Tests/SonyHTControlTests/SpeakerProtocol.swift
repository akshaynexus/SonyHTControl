import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest

typealias Object = [String: Any]

extension XCTestCase {
    func speakerSession(_ replies: [String: Object]) -> URLSession {
        SpeakerProtocol.speaker.reset(replies: replies)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SpeakerProtocol.self]
        let session = URLSession(configuration: config)
        addTeardownBlock { session.invalidateAndCancel() }
        return session
    }
}

/// A request log and canned replies for a mock speaker. A read can issue multiple requests at once.
final class SpeakerStub: @unchecked Sendable {
    struct Request {
        let path: String
        let method: String
        let version: String
        let params: [Object]
    }

    private let lock = NSLock()
    private var replies: [String: Object] = [:]
    private var log: [Request] = []

    var requests: [Request] { lock.withLock { log } }

    func reset(replies: [String: Object]) {
        lock.withLock {
            self.replies = replies
            log = []
        }
    }

    func reply(to request: Request) -> Object {
        lock.withLock {
            log.append(request)
            return replies[request.method] ?? ["result": []]
        }
    }
}

final class SpeakerProtocol: URLProtocol {
    static let speaker = SpeakerStub()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "192.0.2.1")
            XCTAssertEqual(url.port, 10000)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body()) as? Object)
            XCTAssertEqual(json["id"] as? Int, 1)
            let call = try SpeakerStub.Request(path: url.path,
                method: XCTUnwrap(json["method"] as? String),
                version: XCTUnwrap(json["version"] as? String),
                params: XCTUnwrap(json["params"] as? [Object]))
            let data = try JSONSerialization.data(withJSONObject: Self.speaker.reply(to: call))
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    private func body() throws -> Data {
        if let data = request.httpBody { return data }
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open()
        defer { stream.close() }
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 2048)
        while true {
            let count = stream.read(&bytes, maxLength: bytes.count)
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
            if count == 0 { return data }
            data.append(contentsOf: bytes.prefix(count))
        }
    }
}
