#if canImport(Darwin) && !os(watchOS)
import Foundation

extension SonyHTClient {
    /// Find nearby systems for a limited time, yielding each verified identity once.
    /// Declare `_sonycast._tcp` and `_googlecast._tcp` in the app's NSBonjourServices.
    /// On macOS this also queries Sony's ScalarWebAPI service over SSDP.
    public static func discover(timeout: TimeInterval = 5, session: URLSession = .shared)
        -> AsyncThrowingStream<SonyHTDevice, Error> {
        AsyncThrowingStream { continuation in
            guard timeout.isFinite, timeout > 0 else { return continuation.finish() }
            let task = Task { @MainActor in
                let browser = TheaterBrowser(session: session, continuation: continuation)
                guard !Task.isCancelled else { return }
                browser.start()
                try? await Task.sleep(nanoseconds: UInt64(min(timeout * 1e9, Double(UInt64.max).nextDown)))
                browser.stop()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

@MainActor
final class TheaterBrowser: NSObject {
    private let session: URLSession
    private let continuation: AsyncThrowingStream<SonyHTDevice, Error>.Continuation
    private var browsers: [NetServiceBrowser] = []
    private var services: [NetService] = []
    private var probes: [String: Task<Void, Never>] = [:]
    private var seen = Set<String>()
    private var failedBrowsers = 0
    private var stopped = false
    #if os(macOS)
    private var ssdp: DispatchSourceRead?
    #endif

    init(session: URLSession, continuation: AsyncThrowingStream<SonyHTDevice, Error>.Continuation) {
        self.session = session
        self.continuation = continuation
    }

    func start() {
        for type in ["_sonycast._tcp.", "_googlecast._tcp."] {
            let browser = NetServiceBrowser()
            browsers.append(browser)
            browser.delegate = self
            browser.searchForServices(ofType: type, inDomain: "local.")
        }
        #if os(macOS)
        ssdp = SSDP.search { [weak self] host in self?.inspect(host) }
        #endif
    }

    func stop() {
        stopped = true
        for browser in browsers {
            browser.delegate = nil
            browser.stop()
        }
        for service in services {
            service.delegate = nil
            service.stop()
        }
        for probe in probes.values { probe.cancel() }
        #if os(macOS)
        ssdp?.cancel()
        #endif
        if !Task.isCancelled, seen.isEmpty, failedBrowsers > 0, failedBrowsers == browsers.count {
            continuation.finish(throwing: SonyHTError.discoveryUnavailable)
        } else {
            continuation.finish()
        }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        failedBrowsers += 1
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard !stopped else { return }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 3)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        for data in sender.addresses ?? [] {
            guard data.count >= MemoryLayout<sockaddr_in>.size else { continue }
            let address = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
            guard address.sin_family == AF_INET else { continue }
            inspect(String(cString: inet_ntoa(address.sin_addr)))
        }
    }

    // A Cast advertisement alone doesn't establish that the host speaks Sony Audio Control.
    func inspect(_ host: String) {
        guard !stopped, probes[host] == nil,
              let speaker = try? SonyHTClient(address: host, session: session) else { return }
        probes[host] = Task { [weak self] in
            guard !Task.isCancelled, let device = try? await speaker.identify(), !Task.isCancelled, let self,
                  seen.insert(device.id).inserted else { return }
            continuation.yield(device)
        }
    }
}

// NetService schedules these delegates on the main run loop where browsing started.
#if compiler(>=6.0)
extension TheaterBrowser: @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {}
#else
extension TheaterBrowser: NetServiceBrowserDelegate, NetServiceDelegate {}
#endif
#endif
