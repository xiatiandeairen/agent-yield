<div align="center">

# agent-yield

**让 agent 和你轮流用同一台 Mac：agent 要用键盘、鼠标或屏幕时先问你，你一碰它就停。**

放行一次就可以走开，几个 agent 按顺序来。<br>
回来动一下鼠标，电脑又是你的。

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey?logo=apple)](#安装)
[![Swift](https://img.shields.io/badge/swift-6.0%2B-f05138?logo=swift&logoColor=white)](Package.swift)
[![Claude Code skill](https://img.shields.io/badge/Claude%20Code-skill-d97757)](skill/SKILL.md)
[![License](https://img.shields.io/badge/license-MIT%20%2F%20Apache--2.0-blue)](#许可证)

[English](README.md) · 简体中文

[快速开始](#快速开始) · [用法](#用法) · [工作原理](#工作原理) · [常见问题](#常见问题)

</div>

<br>

```console
$ ay take --uses mouse,keyboard --about 40s --title "Finder: drag files" &
$ ay list
1 等人放行 · 占鼠标、键盘 · Finder: drag files
$ ay done 1
1 号已跳过
1 号被跳过，这件先别做
```

<sub>真实输出。agent 取了票，1 号在等你放行，你把它跳过了。最后一行是在等的 agent 收到的回答。</sub>

## 目录

- [为什么要有 agent-yield](#为什么要有-agent-yield)
- [快速开始](#快速开始)
- [安装](#安装)
- [用法](#用法)
- [工作原理](#工作原理)
- [它会碰什么](#它会碰什么)
- [常见问题](#常见问题)
- [参与贡献](#参与贡献)
- [许可证](#许可证)

## 为什么要有 agent-yield

有些事只能在真实桌面上做：拖一个文件、点一个没有命令行的 App、录屏。agent 做的时候，你打的字会落进别的窗口；两个 agent 同时做，会互相弄坏。

| 问题 | agent-yield 怎么做 |
| --- | --- |
| 你正打字，agent 抢走鼠标 | 它先取票等着。你放行、并且停手之后才开始 |
| 你回来了，agent 还在点 | 你一碰就收回，agent 在队伍里的位置不变 |
| 两个 agent 同时要用桌面 | 全机一个队伍，一次一张票 |
| 窗口、鼠标、剪贴板都不是你走时的样子 | 还票时恢复前台 App、鼠标位置和剪贴板 |

边界：它只管轮到谁。agent 的活不由它跑，没取票的程序它也拦不住。

## 快速开始

```bash
git clone https://github.com/xiatiandeairen/agent-yield
cd agent-yield
./install.sh
```

然后在 Claude Code 里交代任务时加一句"占我电脑前先问我"。它要用桌面时，屏幕上会出现一个小提示请你放行。点"放行"，停手，大约 30 秒后 agent 开始。

## 安装

需要 macOS 14 以上和 Swift 6 工具链（Xcode 16 以上）。`install.sh` 会编译 `ay`、放到 `~/.local/bin/ay`，再把 skill 链接到 `~/.claude/skills/agent-yield`。`~/.local/bin` 要在 `PATH` 里。

`ay` 要能察觉你回来，需要系统授权。如果它说听不到键鼠，请到 系统设置 › 隐私与安全性 › 输入监听，打开运行 agent 的那个 App（比如终端）。没有授权就不叫号。

## 用法

你用的：

```bash
ay list          # 谁在等，谁在用
ay go            # 放行，和点提示上的"放行"一样
ay stop          # 收回放行
ay done <票号>   # 跳过一张还没叫到的票
```

agent 用的：

```bash
ay take --uses mouse,keyboard --about 40s --title "访达 拖文件"   # 等着，叫到号才返回
ay list <票号>   # 还在我手上吗，每一步之前看
ay done <票号>   # 做完还票
ay take <票号>   # 被打断后用原号接着排
```

`--uses` 可以写一个或几个，用逗号隔开：

| 值 | agent 占着的时候 |
| --- | --- |
| `keyboard`、`mouse`、`all` | 你要先别动 |
| `screen`、`clipboard` | 你照常用，放行后马上叫号 |

| 退出码 | 意思 | 调用方怎么办 |
| --- | --- | --- |
| 0 | 成功。`take` 是轮到你了，`list <票号>` 是还在手上 | 继续 |
| 1 | 后台进程起不来 | 不占用桌面，报告出来 |
| 2 | 写法不对 | 改命令 |
| 3 | 不在你手上：被跳过、被收回或没有这个号 | 停手 |
| 4 | 现在取不了，原因见输出 | 把原因告诉用户 |

## 工作原理

```mermaid
flowchart LR
    A[agent 取票] --> B{放行了吗}
    B -- 没有 --> C[提示请你放行]
    C -- 放行 --> D
    B -- 放行了 --> D[你停手 30 秒]
    D --> E[倒数 6 秒]
    E --> F[轮到 agent]
    F -- 还票 --> G[恢复桌面]
    F -- 你碰了电脑 --> H[收回]
    H --> A
```

- **分得清是你还是 agent。** 每个键鼠事件都带着发送它的进程号，来自硬件的没有，所以程序模拟的点击不会被当成你。
- **越打断等得越久。** 打断一次占用或倒数后，下次要停手 60 秒才开始，再下次 180 秒。
- **卡住的 agent。** 超过预估时间、又 2 分钟没看票，就收回。
- **需要时才有进程。** 第一张票把后台进程拉起来，队伍只在内存里。

## 它会碰什么

- **键鼠**：只看有没有事件、是不是来自硬件，不读也不记按了什么。
- **网络**：不联网。
- **文件**：`~/.local/state/agent-yield/` 里有套接字、锁和 `log.jsonl`。日志记取票时间、占了什么、为什么结束，不记标题。
- **锁屏**：有放行的票在等或在用时保持亮屏，随进程失效，不改系统设置。

## 常见问题

<details>
<summary><b>agent 能不能不理它？</b></summary>

能。这是约定，不是沙箱。skill 会要求 agent 先取票；不知道 `ay` 的程序拦不住。
</details>

<details>
<summary><b>我回来时正在做的那一步怎么办？</b></summary>

`ay` 停不了它。agent 每一步之前都看票，所以当前这步会做完，下一步不再发。等 agent 停手后才叫下一张票。
</details>

<details>
<summary><b>我现在不想放行。</b></summary>

不用管。提示 5 秒后消失，之后隔得越来越久再出现三次，然后就不再打扰，直到有新的票。随时可以用 `ay go` 放行。
</details>

## 参与贡献

欢迎提 issue 和 pull request。发改动前跑 `swift test`，并读一下 [AGENTS.md](AGENTS.md) 里代码要守的规则。改了 `Sources/ay`，另把 `XDG_STATE_HOME` 设到临时目录，真的走一遍取票、放行、还票。

## 许可证

可任选 [Apache License, Version 2.0](LICENSE-APACHE) 或 [MIT license](LICENSE-MIT)。
