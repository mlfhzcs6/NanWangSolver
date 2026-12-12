#!/bin/bash
# 依赖：macOS + Xcode。在 Linux/Ubuntu 上只生成源码，不编译。
# 用法：把整个 NanWangSolver 目录拖到 Mac 上，执行 build.sh
set -e
cd "$(dirname "$0")"
mkdir -p App/Resources
cp Resources/*.png App/Resources/ 2>/dev/null || true
cat > App/project.yml <<'YML'
name: NanWangSolver
options:
  bundleIdPrefix: com.nanwang
targets:
  NanWangSolver:
    type: application
    platform: iOS
    deploymentTarget: "15.0"
    sources: [Sources]
    settings:
      base:
        INFOPLIST_KEY_UILaunchScreen_Generation: YES
        CODE_SIGN_STYLE: Automatic
YML
echo "用 XcodeGen 生成工程: brew install xcodegen && cd App && xcodegen && open NanWangSolver.xcodeproj"
