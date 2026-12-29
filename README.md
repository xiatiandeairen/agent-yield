<div align="center">

# agent-yield

**Lets coding agents and you take turns on one Mac: an agent asks before it uses your keyboard, mouse or screen, and stops the moment you touch them.**

You release the queue once, walk away, and each agent gets its turn.<br>
Come back and move the mouse, and the Mac is yours again.

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey?logo=apple)](#install)
[![Swift](https://img.shields.io/badge/swift-6.0%2B-f05138?logo=swift&logoColor=white)](Package.swift)
[![Claude Code skill](https://img.shields.io/badge/Claude%20Code-skill-d97757)](skill/SKILL.md)
[![License](https://img.shields.io/badge/license-MIT%20%2F%20Apache--2.0-blue)](#license)

English · [简体中文](README.zh-CN.md)

[Quick start](#quick-start) · [Usage](#usage) · [How it works](#how-it-works) · [FAQ](#faq)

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

<sub>Real output; the command, the banner and the skill speak Chinese. An agent takes a ticket, ticket 1 waits for you to release it, and you skip it. The last line is the answer the waiting agent gets: "ticket 1 was skipped, leave this one for now".</sub>

## Contents

- [Why agent-yield](#why-agent-yield)
- [Quick start](#quick-start)
- [Install](#install)
- [Usage](#usage)
- [How it works](#how-it-works)
- [What it touches](#what-it-touches)
- [FAQ](#faq)
- [Contributing](#contributing)
- [License](#license)

## Why agent-yield

Some work can only be done on the real desktop: dragging a file, clicking through an app that has no command line, recording the screen. While an agent does that, your typing lands in the wrong window, and two agents doing it at once ruin each other's work.

| Problem | What agent-yield does |
| --- | --- |
| An agent grabs the mouse while you are typing | It takes a ticket and waits. Nothing starts until you release the queue and have stopped using the keyboard and mouse |
| You come back and the agent keeps clicking | Your first touch takes the turn back. The agent keeps its place in the queue |
| Two agents want the desktop at the same time | One queue for the whole Mac, one ticket at a time |
| Your window, pointer and clipboard are not where you left them | The front app, pointer and clipboard are put back when the ticket is returned |

Boundary: it only decides whose turn it is. It does not run the agent's work, and it cannot block a program that never takes a ticket.

## Quick start

```bash
git clone https://github.com/xiatiandeairen/agent-yield
cd agent-yield
./install.sh
```

Then tell Claude Code "ask me before you take over my Mac" together with the task. When it needs the desktop, a small banner asks you to release the queue. Click 放行 (release), stop touching the Mac, and the agent starts after about 30 seconds.

## Install

You need macOS 14 or later and a Swift 6 toolchain (Xcode 16 or later). `install.sh` builds `ay`, copies it to `~/.local/bin/ay` and links the skill to `~/.claude/skills/agent-yield`. Make sure `~/.local/bin` is on your `PATH`.

macOS has to let `ay` notice when you come back. If `ay` says it cannot hear the keyboard and mouse, open System Settings › Privacy & Security › Input Monitoring and turn on the app that runs your agent, such as your terminal. Without it no ticket is called.

## Usage

For you:

```bash
ay list          # who is waiting, who has the Mac
ay go            # release the queue; the same as clicking 放行 on the banner
ay stop          # take the release back
ay done <id>     # skip a ticket that has not been called yet
```

For the agent:

```bash
ay take --uses mouse,keyboard --about 40s --title "Finder: drag files"   # wait; returns when called
ay list <id>     # still mine? checked before every step
ay done <id>     # finished, give the Mac back
ay take <id>     # queue again with the same number after being interrupted
```

`--uses` takes one or more of these, separated by commas:

| Value | While the agent has it |
| --- | --- |
| `keyboard`, `mouse`, `all` | You need to keep your hands off |
| `screen`, `clipboard` | You can go on working. It is called as soon as you release the queue |

| Exit code | Meaning | What the caller does |
| --- | --- | --- |
| 0 | Done. For `take`: your turn. For `list <id>`: still yours | Go on |
| 1 | The background process did not start | Do not use the desktop; report it |
| 2 | Wrong usage | Fix the command |
| 3 | Not yours: skipped, taken back, or no such ticket | Stop |
| 4 | No ticket can be given now; the output says why | Tell the user the reason |

## How it works

```mermaid
flowchart LR
    A[Agent takes a ticket] --> B{Released?}
    B -- no --> C[Banner asks you]
    C -- release --> D
    B -- yes --> D[You stop for 30 s]
    D --> E[6 s countdown]
    E --> F[Agent's turn]
    F -- returned --> G[Desktop put back]
    F -- you touch the Mac --> H[Turn taken back]
    H --> A
```

- **Telling you from the agent.** Every input event carries the id of the process that sent it. Hardware events have none, so a click made by a program is never mistaken for you.
- **Backing off.** Interrupt a turn or a countdown and the next one waits 60 seconds of quiet, then 180.
- **Stuck agents.** An agent that runs past its estimate and has not looked at its ticket for 2 minutes loses the turn.
- **One process, only when needed.** A background process starts with the first ticket and holds the queue in memory.

## What it touches

- **Input**: it sees that an event happened and whether it came from hardware. It does not read or store which key or button it was.
- **Network**: none.
- **Files**: `~/.local/state/agent-yield/` holds the socket, a lock and `log.jsonl`, which records ticket times, what was used and why a ticket ended. Titles are not written to it.
- **Screen lock**: the Mac is kept awake while released tickets are waiting or running. This ends with the process; no system setting is changed.

## FAQ

<details>
<summary><b>Can an agent ignore it?</b></summary>

Yes. It is an agreement, not a sandbox. The skill tells the agent to take a ticket first; a program that does not know about `ay` is not stopped.
</details>

<details>
<summary><b>What happens to the step that is running when I come back?</b></summary>

`ay` cannot stop it. The agent checks its ticket before every step, so the current step finishes and the next one is not sent. The next ticket is called only after the agent has stopped.
</details>

<details>
<summary><b>I do not want to release the queue now.</b></summary>

Do nothing. The banner goes away after 5 seconds, comes back three more times at growing intervals, and then stays quiet until something new asks. `ay go` works at any time.
</details>

## Contributing

Issues and pull requests are welcome. Run `swift test` before sending a change, and read [AGENTS.md](AGENTS.md) for the rules the code has to keep. If you change `Sources/ay`, also go through one real take, release and return, with `XDG_STATE_HOME` set to a temporary folder.

## License

Licensed under either of [Apache License, Version 2.0](LICENSE-APACHE) or [MIT license](LICENSE-MIT) at your option.
