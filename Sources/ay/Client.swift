import Foundation

enum Client {
    /// 问一句，等回答。后台进程不在时，只有取票才把它拉起来；中途没了就带着原票号重新报到。
    static func ask(_ request: Request, absent: Reply) -> Reply {
        var request = request
        var silent = 0
        while silent < 5 {
            guard let line = connect(start: request.verb == "take") else {
                return request.verb == "take" ? Reply(code: 1, text: "后台进程起不来，没取到票") : absent
            }
            defer { close(line.fd) }
            line.send(request)
            while let reply = line.receive(Reply.self) {
                // 取票先回一个号，之后才是结果
                if reply.code == Client.numbered {
                    if let ticket = reply.ticket { request = ticket }
                    silent = 0
                    continue
                }
                line.send(Reply(code: 0, text: "收到"))
                return reply
            }
            silent += 1
            usleep(200_000)
        }
        return Reply(code: 1, text: "后台进程没有回答")
    }

    static let numbered: Int32 = -1

    private static func connect(start: Bool) -> Line? {
        for attempt in 0..<50 {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            if Line.address({ Darwin.connect(fd, $0, $1) }) == 0 { return Line(fd) }
            close(fd)
            guard start else { return nil }
            if attempt % 10 == 0 { launch() }
            usleep(100_000)
        }
        return nil
    }

    /// 放进自己的会话里跑，关掉 agent 的会话不会带走它。
    private static func launch() {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var files: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&files)
        for fd in 0...2 as ClosedRange<Int32> { posix_spawn_file_actions_addopen(&files, fd, "/dev/null", O_RDWR, 0) }
        posix_spawn_file_actions_addchdir_np(&files, "/")
        var size = UInt32(4096)
        var path = [CChar](repeating: 0, count: 4096)
        _NSGetExecutablePath(&path, &size)
        let args = [strdup("ay"), strdup("serve"), nil]
        var pid = pid_t()
        posix_spawn(&pid, path, &files, &attr, args, environ)
    }

    /// 往上找不是 shell 的各层进程。最里面的当作这个会话，它没了票就作废。
    static func session() -> [Int32] {
        var found: [Int32] = []
        let passing: Set = ["sh", "bash", "zsh", "dash", "fish", "env", "timeout", "nohup", "login"]
        var pid = getppid()
        while pid > 1 {
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { break }
            var buffer = [CChar](repeating: 0, count: 4096)
            proc_pidpath(pid, &buffer, 4096)
            let name = URL(fileURLWithPath: String(cString: buffer)).lastPathComponent
            if !passing.contains(name) && !name.lowercased().hasPrefix("python") { found.append(pid) }
            pid = Int32(info.pbi_ppid)
        }
        return found
    }
}
