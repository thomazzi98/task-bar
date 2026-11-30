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

/// Tells when the Mac's network changed, for as long as it is kept: a change of Wi-Fi, a cable. It
/// does nothing until something changes, and nothing after it is stopped.
///
/// It watches the Wi-Fi and the wired network on their own, and not the Mac's network as a whole:
/// with a VPN up the whole path's gateway is the VPN's, which would end the sharing every time the
/// VPN reconnected, though the network the phone is on never moved.
///
/// Not actor-isolated, and the path handlers are formed here: the system calls them on `queue`.
final class NetworkChangeWatcher: @unchecked Sendable {
    /// One value for each report of either network: whether it describes a different network from
    /// the previous report of the same one. The first report of each is only the starting point.
    let changes: AsyncStream<Bool>
    private let continuation: AsyncStream<Bool>.Continuation
    private let monitors: [NWPathMonitor]
    private let queue = DispatchQueue(label: "io.github.thomazzi98.taskbar.remote-network")
    /// One for each monitor, touched only on `queue`.
    private var watches: [RemoteNetworkWatch]

    init() {
        // Every report counts, so none may be dropped for a newer one: a change followed at once by
        // the report that settles it must still be seen as a change.
        (changes, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .unbounded)
        monitors = [NWPathMonitor(requiredInterfaceType: .wifi), NWPathMonitor(requiredInterfaceType: .wiredEthernet)]
        watches = monitors.map { _ in RemoteNetworkWatch() }
        for (index, monitor) in monitors.enumerated() {
            monitor.pathUpdateHandler = { [weak self] path in self?.report(path, from: index) }
            monitor.start(queue: queue)
        }
    }

    func stop() {
        for monitor in monitors { monitor.cancel() }
        continuation.finish()
    }

    private func report(_ path: NWPath, from index: Int) {
        let fingerprint = RemoteNetworkFingerprint(
            interfaces: path.availableInterfaces.map(\.name), gateways: path.gateways.map { "\($0)" }
        )
        continuation.yield(watches[index].report(fingerprint))
    }
}
