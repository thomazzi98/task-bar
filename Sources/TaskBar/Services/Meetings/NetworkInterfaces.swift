import Darwin
import Foundation
import Network
import TaskBarCore

/// What this Mac's network interfaces are, read when the remote view is turned on and again when the
/// network changes. Nothing reads it while the view is off.
enum NetworkInterfaces {
    /// Every IPv4 address of an interface that is up, with the interface's name.
    static func current() -> [RemoteInterface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }

        var found: [RemoteInterface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let flags = Int32(entry.pointee.ifa_flags)
            let isUp = flags & IFF_UP != 0 && flags & IFF_RUNNING != 0
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let text = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            found.append(RemoteInterface(name: String(cString: entry.pointee.ifa_name), address: text, isUp: isUp))
        }
        return found
    }
}

/// Tells when the Mac's network changed, for as long as it is kept: a change of Wi-Fi, a cable, a
/// VPN. It does nothing until something changes, and nothing after it is stopped.
///
/// Not actor-isolated, and the path handler is formed here: the system calls it on its own queue.
final class NetworkChangeWatcher: @unchecked Sendable {
    let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "io.github.thomazzi98.taskbar.remote-network")

    init() {
        (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let continuation = continuation
        monitor.pathUpdateHandler = { _ in continuation.yield() }
        monitor.start(queue: queue)
    }

    func stop() {
        monitor.cancel()
        continuation.finish()
    }
}
