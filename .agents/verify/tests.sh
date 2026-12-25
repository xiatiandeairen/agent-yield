#!/bin/bash
# 跑全部测试，留一份 xcresult。用 xcodebuild 是因为 swift test 产不出能逐条核对的记录。
cd "$(dirname "$0")/../.." || exit 1
out="$(mktemp -d)/tests.xcresult"
xcodebuild test -scheme agent-yield -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode -resultBundlePath "$out" -quiet
code=$?
echo "record=$out format=xcresult"
exit $code
