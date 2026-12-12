# 南妄解卡工具 · iOS 版（SwiftUI 源码工程）

从 Android APK 1:1 移植的解卡核心：
- `solveForHwid`（HWID → start → 解链 → 白名单校验）
- `solveNoHwid`（免 HWID）
- `solveFromLink` / `solveChain`（回调链跟随）
- `solveBatch`（批量，并发 + 重试）
- step 请求里的 AES-CTR meta/stream 加密用 CommonCrypto 实现，与 APK 中的 `aesCtrHex` 算法一致

## 平台差异（Android → iOS）
| Android | iOS |
|---|---|
| 读写 Delta 目录写回卡密 | 存 Keychain + Documents/cardkeys.txt，并复制到剪贴板 |
| AlarmManager 22h 定时续期 | 记录到期时间，打开 App 时自动续期（iOS 后台网络受限） |
| root 读 HWID | 手动填 / 剪贴板识别 |

## 在 Mac 上编 ipa
1. `brew install xcodegen`
2. `cd NanWangSolver && xcodegen generate`
3. Xcode 打开 `NanWangSolver.xcodeproj`，选 iOS 目标，`Product → Archive`
4. Organizer 里 `Distribute App`（自签：选 Ad-hoc / 用 AltStore、Sideloadly 侧载）

没有 Mac 时：把 Sources 目录扔进任一在线 SwiftUI 编译服务或租一台云 Mac 跑 `xcodebuild archive -project NanWangSolver.xcodeproj -scheme NanWangSolver -archivePath build/NanWangSolver.xcarchive -allowProvisioningUpdates`
