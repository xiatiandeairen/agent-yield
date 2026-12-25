#!/bin/bash
# 编译并装到 ~/.local/bin/ay，再把 skill 链到 Claude Code。重复跑没有副作用。
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
mkdir -p ~/.local/bin ~/.claude/skills
# 先放旁边再改名：正在跑的后台进程不受影响，下次才用新的
cp .build/release/ay ~/.local/bin/.ay.new && mv -f ~/.local/bin/.ay.new ~/.local/bin/ay
link=~/.claude/skills/agent-yield
if [ -e "$link" ] && [ ! -L "$link" ]; then echo "$link 已存在，不是链接，没有动它" >&2; exit 1; fi
ln -sfn "$PWD/skill" "$link"
echo "已装：~/.local/bin/ay，skill 链到 $link"
