# 没有 Mac 的编 ipa 方案

## ① 云 Mac（最正规，能出签名 ipa）
- MacinCloud / Manning / AWS EC2 Mac：按时租一台，跑一次命令就行
  ```
  xcodebuild archive -project NanWangSolver.xcodeproj -scheme NanWangSolver \
    -archivePath build/app.xcarchive -allowProvisioningUpdates
  xcodebuild -exportArchive -archivePath build/app.xcarchive \
    -exportOptionsPlist export.plist -exportPath build/
  ```
- GitHub Actions 也有 macos-14 runner 可以白嫖（免费账户每月 2000 分钟，macOS 算 10 倍费率）

## ② 把源码推 GitHub，Actions 自动出 ipa（推荐，免费）
工作流示例 `.github/workflows/build.yml`：
```yaml
name: Build IPA
on: [push, workflow_dispatch]
jobs:
  build:
    runs-on: macos-14
    steps:
      - uses: actions/checkout@v4
      - run: brew install xcodegen
      - run: cd NanWangSolver && xcodegen generate
      - run: cd NanWangSolver && xcodebuild archive -project NanWangSolver.xcodeproj \
             -scheme NanWangSolver -archivePath build/app.xcarchive \
             CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY=""
      - run: cd NanWangSolver && mkdir -p build/Payload && \
             cp -r build/app.xcarchive/Products/Applications/NanWangSolver.app build/Payload/ && \
             cd build && zip -r NanWangSolver-unsigned.ipa Payload
      - uses: actions/upload-artifact@v4
        with:
          name: ipa
          path: NanWangSolver/build/NanWangSolver-unsigned.ipa
```
出来是**未签名 ipa**，装到手机用：
- AltStore / SideStore（手机自签，7 天重签一次，免费 Apple ID 即可）
- Sideloadly / Xcode sideload tools
- TrollStore（iOS 14–16.6.1 / 17.0 部分版本，免签永久）

## ③ 在线编译服务
- Codemagic（免费额度每月 500 分钟，iOS 真机构建）
- AppCenter（已停 iOS 新建，不推荐）

## ④ 不走 ipa，直接手机用
iOS 没有像 Android 那样随意装 APK 的口子，绕不开签名这一步。
如果只是要功能，把 Solver.swift 核心移植成 iPhone 上能跑的：
- **Pythonista / a-Shell / Scriptable**（App Store 付费/免费脚本环境）→ 把 Solver.swift 的 HTTP 逻辑改写成 Python/JS 版，几十行就能跑
- **Shortcut（快捷指令）**：直接调 API 也能做最简版本

要不要我给你补一个 Pythonista / 快捷指令版本？手机上就能直接跑，不用编译、不用签名。
