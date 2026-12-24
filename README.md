<div align="center">

# LongShot（长截屏）

**原生 iOS 长截屏与智能拼图应用 · 100% 本地离线 · 零广告 · 零联网**

[![iOS](https://img.shields.io/badge/iOS-18.0+-007AFF?style=flat-square&logo=apple&logoColor=white)](https://github.com/Mrooze-zeng/longshot-ios)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://github.com/Mrooze-zeng/longshot-ios)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF?style=flat-square)](https://github.com/Mrooze-zeng/longshot-ios)
[![Languages](https://img.shields.io/badge/Languages-10-34C759?style=flat-square)](#-全球通用多语言)
[![Offline](https://img.shields.io/badge/Privacy-100%25%20Offline-5856D6?style=flat-square)](#-隐私与工程合规)

[官网展示 (GitHub Pages)](https://mrooze-zeng.github.io/longshot-ios/) · [隐私政策](https://mrooze-zeng.github.io/longshot-ios/privacy.html) · [使用方式](#-使用方式) · [构建运行](#-在-macos--xcode-上构建与运行) · [反馈建议](https://github.com/Mrooze-zeng/longshot-ios/issues/new)

</div>

---

## 界面预览（真机实拍）

| 首页 | 下拉控制中心 | 统一画布编辑 | 隐私与设置 | 历史记录 |
| :---: | :---: | :---: | :---: | :---: |
| <img src="docs/appstore/screenshot-1-home.png" alt="LongShot 首页" width="170" /> | <img src="docs/appstore/screenshot-2-control-center.png" alt="下拉控制中心" width="170" /> | <img src="docs/appstore/screenshot-3-editor.png" alt="统一预览画布" width="170" /> | <img src="docs/appstore/screenshot-4-privacy.png" alt="设置与权限" width="170" /> | <img src="docs/appstore/screenshot-5-history.png" alt="历史记录" width="170" /> |

---

## 核心功能与优势

- **双向滚动录屏长截屏（ReplayKit + ControlWidget）**
  - 支持从上向下 / 从下向上双向滚动录屏；停止后推送完成通知，点按即可自动合成长图并保存到历史记录。
  - 扩展内置 `os_proc_available_memory()` 内存水位保护，接近 50MB 系统上限时自动降频或安全停止新帧写入。
- **右侧滚动条彻底去除（局部 patch 修补）**
  - `ScrollbarCleaner` 自动扫描并检测各帧右侧边缘的所有垂直滚动指示条，通过微小局部修补块线性插值完全去除（避免整帧拷贝，显著降低内存峰值）。
- **智能去重与广色域像素对齐**
  - 多波段灰度签名 + 1:1 垂直像素精细对齐，自动剔除重复帧、回弹帧及固定状态栏/导航栏/Home Indicator，保留 Display P3 广色域与 EXIF 方向。
- **同画布自由裁剪、不可逆打码与撤销复原**
  - 预览页顶部悬浮胶囊直接切换 **`浏览 | 裁剪 | 打码`**，无独立弹窗：
    - `裁剪`：四边高对比度蓝白拖拽手柄 + 底部头尾快捷滑块，实时显示目标像素尺寸（保持原导出格式）。
    - `打码`：锁定滚动单指框选，**默认采用 100% 不透明纯黑实心覆盖**（彻底丢弃底层像素，不可逆防 AI / 超分还原），也支持切换为大块强马赛克。
  - 支持 **分步撤销（`↶`）**（最多 5 步内存快照）与 **`复原原图`** 一键回到初始截图。
- **低内存切片预览 & 超长图分段导出**
  - `TiledLongImageView` 对 `> 4000px` 的超长图自动按 `2048px` 切片异步渲染至 `LazyVStack`。
  - 支持按设定高度阈值分段保存至相册，避免在社交/聊天软件中被大幅压缩模糊。
- **快捷指令 & Siri & 权限管理**
  - 提供 `StitchImagesIntent`（后台直接传入多图拼图输出）与 `StartLongScreenshotIntent`（可绑定操作按钮 / 轻点背面 / Siri）。
  - 「设置 → 权限管理」实时查看通知与网络权限状态，一键直达系统应用设置页。
- **性能与线程安全**
  - `AppGroupStore` 使用 `NSLock` 保护并发读写并缓存共享容器路径；`ThumbnailCache` 后台线程预解码；录屏帧解码移出主线程。

---

## 使用方式

1. **录屏长截屏**：点击首页右侧录屏圆钮，或 **下拉控制中心 → 长按「屏幕录制」→ 选择「长截屏录屏」→ 点击「开始共享」**，切到目标页面缓慢滚动，停止后点按通知即可自动拼图。
2. **相册多图拼接**：点击首页「相册多图导入」选择多张连续截图，在预览页底部缩略图胶片栏拖动调整顺序、继续追加新图并实时重拼。
3. **编辑与导出**：点击底部裁剪图标进行自由四边裁剪，或在右上角菜单中使用「隐私打码」「分段保存至相册」，完成后一键保存、复制或分享。

---

## 全球通用多语言

基于 Apple **String Catalog（`*.xcstrings`）**，完整覆盖 **10 种全球通用语言**（支持在 iOS **设置 → LongShot → 语言** 单独切换）：

`简体中文 (zh-Hans)` · `繁體中文 (zh-Hant)` · `English (en)` · `日本語 (ja)` · `한국어 (ko)` · `Français (fr)` · `Deutsch (de)` · `Español (es)` · `Português (pt-BR)` · `Русский (ru)`

---

## 目录结构

```text
longshot-ios/
├── project.yml                                  # XcodeGen 工程描述文件（一键生成 .xcodeproj）
├── Config/                                      # 各 Target 的 Info.plist 与 Entitlements
├── docs/                                        # GitHub Pages 静态站点与 SVG 界面示意图
│   ├── index.html
│   └── screenshots/*.svg
├── Shared/                                      # 多 Target 共享核心源码
│   ├── Core/                                    # 常量、模型、Darwin 跨进程通知
│   ├── Storage/AppGroupStore.swift              # 线程安全的共享容器存储与路径缓存
│   ├── Stitching/
│   │   ├── OverlapDetector.swift                # 多波段灰度签名与垂直重叠检测
│   │   ├── ScrollbarCleaner.swift               # 右侧滚动条检测与局部 patch 修补
│   │   └── ImageStitcher.swift                  # 纵向拼接、色域回退、分段导出与编码
│   ├── Intents/LaunchControlIntents.swift       # 控制中心按钮 Intent
│   └── Resources/
│       ├── Localizable.xcstrings                # 10 语言共享本地化目录
│       └── PrivacyInfo.xcprivacy                # App Store 隐私清单
├── LongShotBroadcastExtension/                  # ReplayKit 录屏广播扩展（内存水位保护）
├── LongShotControlExtension/                    # iOS 18 下拉控制中心扩展（ControlWidget）
├── LongShotApp/                                 # 主 App（SwiftUI）
│   ├── Components/                              # BroadcastPickerButton / TiledLongImageView
│   ├── Intents/StitchImagesIntent.swift         # 快捷指令后台拼图 & AppShortcutsProvider
│   ├── Services/                                # AppState / ThumbnailCache / PhotoLibraryService
│   └── Views/                                   # Home / PreviewEditor / ImageEditTools / History / Settings
├── Tests/OverlapAndStitchTests.swift            # 重叠检测、滚动条清理与拼接单元测试
└── .github/workflows/ios-build.yml              # GitHub Actions macOS 构建校验（含 concurrency）
```

---

## 隐私与工程合规

- 应用内不包含任何网络请求或广告/统计 SDK，所有图片处理均在设备本地离线完成。
- 已提供 `PrivacyInfo.xcprivacy`，声明 `UserDefaults`（`CA92.1` / `1C8F.1`）及文件时间戳（`C617.1`）等 Required Reason API，并已配置 `ITSAppUsesNonExemptEncryption = false`。
- 中英双语隐私政策页面：[docs/privacy.html](docs/privacy.html)（在线访问：https://mrooze-zeng.github.io/longshot-ios/privacy.html）。
- 仓库内已移除个人 Team ID 与域名标识，统一使用占位符 `com.example.longshot` 与 `group.com.example.longshot`。
- 已内置 [ci_scripts/ci_post_clone.sh](ci_scripts/ci_post_clone.sh)，Xcode Cloud 每次拉取代码后会自动写入北京时间 **`YYYYMMDDHHmm`** 构建号至 3 个 `Info.plist`、安装 XcodeGen 并生成 `LongShot.xcodeproj`；在 Workflow **Environment Variables** 中设置以下变量即可自动注入签名配置：
  - `APPLE_TEAM_ID`（建议勾选 **Secret**）：你的 10 位 Apple Developer Team ID
  - `APP_BUNDLE_ID`：你的正式 Bundle ID（例如 `com.yourname.longshot`，会自动联动替换扩展 ID、Notification 名与 App Group）
  - `APP_GROUP_ID`（可选）：默认自动推导为 `group.<APP_BUNDLE_ID>`

---

## 在 macOS / Xcode 上构建与运行

1. 安装 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 并生成工程：
   ```bash
   brew install xcodegen
   xcodegen generate
   open LongShot.xcodeproj
   ```
2. 在 Xcode 中选中三个 Target（`LongShotApp`、`LongShotBroadcastExtension`、`LongShotControlExtension`）：
   - 在 **Signing & Capabilities** 中选择你自己的 Apple Developer **Team**；
   - 按需替换 `project.yml`、`Config/*.entitlements`、`Config/LongShotApp-Info.plist`、`Shared/Core/AppConstants.swift` 与 `LongShotControlBundle.swift` 中的 Bundle ID / App Group 占位符（`com.example.longshot`）。
3. 连接 iPhone（iOS 18.0+）编译运行（ReplayKit 录屏广播扩展需真机完整测试）。

## 反馈与建议

欢迎前往 [GitHub Issues](https://github.com/Mrooze-zeng/longshot-ios/issues/new) 提交问题或功能建议。
