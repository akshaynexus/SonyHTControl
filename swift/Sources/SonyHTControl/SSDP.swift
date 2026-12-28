#if os(macOS)
import Foundation

/// Search only for Sony's service. Responses arrive by unicast on the sending socket.
enum SSDP {
    static let target = "urn:schemas-sony-com:service:ScalarWebAPI:1"

    @MainActor
    static func search(_ found: @escaping @MainActor (String) -> Void) -> DispatchSourceRead? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = UInt16(1900).bigEndian
        destination.sin_addr.s_addr = inet_addr("239.255.255.250")
        let request = [
            "M-SEARCH * HTTP/1.1", "HOST: 239.255.255.250:1900", "MAN: \"ssdp:discover\"",
            "MX: 2", "ST: \(target)", "", ""
        ].joined(separator: "\r\n")
        let sent = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                request.withCString { sendto(fd, $0, request.utf8.count, 0, address, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
        }
        guard sent == request.utf8.count else { close(fd); return nil }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler {
            var sender = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = withUnsafeMutablePointer(to: &sender) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, MSG_DONTWAIT, $0, &length)
                }
            }
            // Never follow a LOCATION header to a different host or a device-supplied URL.
            guard count > 0, sender.sin_family == AF_INET,
                  isSonyResponse(String(decoding: buffer.prefix(count), as: UTF8.self)) else { return }
            found(String(cString: inet_ntoa(sender.sin_addr)))
        }
        source.resume()
        return source
    }

    static func isSonyResponse(_ response: String) -> Bool {
        let lines = response.components(separatedBy: "\r\n")
        guard lines.first?.hasPrefix("HTTP/1.1 200 ") == true else { return false }
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            let header = line.split(separator: ":", maxSplits: 1)
            if header.count == 2, header[0].lowercased() == "st" {
                return header[1].trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(target) == .orderedSame
            }
        }
        return false
    }
}
#endif
