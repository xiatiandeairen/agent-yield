import Foundation

/// 命令和后台进程之间一问一答，各是一行 JSON。
struct Request: Codable {
    var verb: String
    var id: Int?
    var uses: [String]?
    var about: Double?
    var title: String?
    /// 从里到外，取票命令外面的各层进程
    var owners: [Int32]?
}

struct Reply: Codable {
    var code: Int32
    var text: String
    /// 取到的票，命令留着，后台进程没了好重新报到
    var ticket: Request?
}

enum Place {
    static let dir: URL = {
        let base = ProcessInfo.processInfo.environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? NSHomeDirectory() + "/.local/state"
        return URL(fileURLWithPath: base).appendingPathComponent("agent-yield")
    }()
    static var socket: String { dir.appendingPathComponent("ay.sock").path }
    static var lock: String { dir.appendingPathComponent("ay.lock").path }
    static var log: URL { dir.appendingPathComponent("log.jsonl") }

    static func prepare() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

/// 一条连接，按行收发。
final class Line {
    let fd: Int32
    private var buffer = Data()

    init(_ fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    func send(_ value: some Encodable) {
        guard var data = try? JSONEncoder().encode(value) else { return }
        data.append(10)
        data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return }
                sent += n
            }
        }
    }

    /// 读一行；对方断开时返回空。
    func receive<T: Decodable>(_ type: T.Type) -> T? {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[(end + 1)...])
                return try? JSONDecoder().decode(type, from: line)
            }
            let n = read(fd, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 || buffer.count > 1 << 16 { return nil }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }

    static func address(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = Place.socket
        guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path.utf8) }
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
