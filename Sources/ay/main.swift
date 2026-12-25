import Foundation
import YieldCore

let help = """
ay：agent 和人轮流用这台电脑。要占用先取票，人放行、叫到号才动手，人一碰就让出来。

  ay take --uses <占什么> --about <多久> --title <在做什么>
                      取票并等着，叫到号才返回票号
  ay take <票号>      被收回后用原号接着排，位置不变，同样等到叫号
  ay done <票号>      做完还票；用在还没叫到的票上就是跳过
  ay list [票号]      看队伍；带票号看这张还在不在手上，每一步之前看；超过预估又 2 分钟没看会被收回
  ay go               放行，管到队伍空了为止；只有人亲口说了才能替他敲
  ay stop             收回放行；同上

--uses   可用逗号写多个。要人让开：keyboard mouse all；人能照常用：screen clipboard
--about  大约占多久，不含等号的时间，例如 40s、3m
--title  给人看的一句话，例如 "访达 拖文件"

退出码：0 成功（take 是叫到了，list <票号> 是还在手上）；3 不在你手上（被跳过、被收回、没有这个号）；
4 现在取不了，原因见输出；2 写法不对；1 后台进程起不来
"""

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n写法见 ay --help\n").utf8))
    exit(2)
}

func finish(_ reply: Reply) -> Never {
    let out = reply.code == 0 || reply.code == 3 ? FileHandle.standardOutput : .standardError
    out.write(Data((reply.text + "\n").utf8))
    exit(reply.code)
}

func number(_ text: String) -> Int {
    guard let id = Int(text), id > 0 else { fail("票号要写数字：\(text)") }
    return id
}

func seconds(_ text: String) -> Double {
    let units: [Character: Double] = ["s": 1, "m": 60, "h": 3600]
    let unit = text.last.flatMap { units[$0] }
    guard let value = Double(unit == nil ? text : String(text.dropLast())), value > 0, value.isFinite, value * (unit ?? 1) <= 86400 else {
        fail("--about 写成 40s 或 3m：\(text)")
    }
    return value * (unit ?? 1)
}

func take(_ args: [String]) -> Never {
    let gone = Reply(code: 1, text: "")
    if args.count == 1, !args[0].hasPrefix("-") {
        finish(Client.ask(Request(verb: "take", id: number(args[0]), owners: Client.session()), absent: gone))
    }
    var request = Request(verb: "take", uses: [], owners: Client.session())
    var rest = args[...]
    while let flag = rest.popFirst() {
        guard let value = rest.popFirst() else { fail("\(flag) 后面少了内容") }
        switch flag {
        case "--uses":
            for word in value.split(separator: ",") {
                let word = word.trimmingCharacters(in: .whitespaces)
                guard Resource(rawValue: word) != nil else { fail("--uses 不认识 \(word)") }
                if !request.uses!.contains(word) { request.uses!.append(word) }
            }
        case "--about": request.about = seconds(value)
        case "--title": request.title = String(value.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(200))
        default: fail("不认识 \(flag)")
        }
    }
    guard !request.uses!.isEmpty, request.about != nil, request.title?.isEmpty == false else { fail("--uses、--about、--title 都要写") }
    finish(Client.ask(request, absent: gone))
}

setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
switch (args.first, args.count) {
case ("take", 2...): take(Array(args.dropFirst()))
case ("done", 2):
    let id = number(args[1])
    finish(Client.ask(Request(verb: "done", id: id, owners: Client.session()), absent: Reply(code: 3, text: "没有 \(id) 号")))
case ("list", 1): finish(Client.ask(Request(verb: "list"), absent: Reply(code: 0, text: "没有人在排队")))
case ("list", 2):
    let id = number(args[1])
    finish(Client.ask(Request(verb: "list", id: id), absent: Reply(code: 3, text: "没有 \(id) 号，别再占用；要接着做就重新取票")))
case ("go", 1): finish(Client.ask(Request(verb: "go"), absent: Reply(code: 0, text: "没有要放行的")))
case ("stop", 1): finish(Client.ask(Request(verb: "stop"), absent: Reply(code: 0, text: "没有要收回的")))
case ("serve", 1): MainActor.assumeIsolated { Server.run() }
case (nil, _), ("--help", _), ("-h", _), ("help", _): print(help)
default: fail("不认识的写法：ay \(args.joined(separator: " "))")
}
