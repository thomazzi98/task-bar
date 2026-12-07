import Darwin
import Foundation

/// A reader of the event stream that stops reading: it asks for the stream and then never reads a
/// byte, with a receive buffer as small as the system allows, so the answers the Mac sends it pile up
/// until nothing more is accepted. It is what `--meeting-remote-serve --stalled-readers` connects, to
/// see that such a reader does not keep a place, a count or a socket after the Mac has let it go.
///
/// It talks to the server over a real socket of this process, so what the server does about it is the
/// same as for a phone whose browser stopped reading.
struct MeetingRemoteStalledReader {
    let descriptor: Int32

    /// Connects to `host:port` and asks for `path`, or nil when the connection was not made.
    static func open(host: String, port: UInt16, path: String) -> MeetingRemoteStalledReader? {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        // Before connecting, or the window the server is told about is already the large one.
        var buffer: Int32 = 1024
        setsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &buffer, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else {
            Darwin.close(descriptor)
            return nil
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        let request = Array("GET \(path) HTTP/1.1\r\nHost: \(host)\r\n\r\n".utf8)
        guard connected == 0, write(descriptor, request, request.count) == request.count else {
            Darwin.close(descriptor)
            return nil
        }
        return MeetingRemoteStalledReader(descriptor: descriptor)
    }

    func close() {
        Darwin.close(descriptor)
    }
}
