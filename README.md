# LongShot（长截屏）

基于 **SwiftUI + iOS 18 + Swift 6** 开发的原生 iOS 长截屏应用，100% 本地离线处理、零联网请求，支持 **10 种全球通用语言**（简体中文 / 繁體中文 / English / 日本語 / 한국어 / Français / Deutsch / Español / Português / Русский）、深色模式与浅色/深色双图标。

## 界面预览

> 注：以下为 iOS 27（Liquid Glass 液态玻璃风格）UI 设计概念预览图，实际运行效果以真机编译为准。

| 首页 | 下拉控制中心触发 | 长图预览与编辑 | 隐私马赛克打码 |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/home-preview.jpg" alt="首页" width="210" /> | <img src="docs/screenshots/control-center.jpg" alt="控制中心下拉栏触发" width="210" /> | <img src="docs/screenshots/preview-editor.jpg" alt="长图预览与编辑" width="210" /> | <img src="docs/screenshots/privacy-redact.jpg" alt="隐私打码" width="210" /> |

## 核心功能

- **滚动长截屏（控制中心 / ReplayKit）**
  - 在 App 首页点击录屏按钮，或 **下拉打开控制中心 → 长按「屏幕录制」→ 选择「长截屏录屏」→ 点击「开始共享」**。
  - 支持从上向下 / 从下向上双向滚动录屏，停止录屏后推送完成通知，点按即可自动合成长图并保存到历史记录。
  - 扩展内置 `os_proc_available_memory()` 内存水位保护，接近系统上限时自动放宽采样或安全停止新帧写入，防止扩展被系统终止。
- **快捷指令 & Siri**
  - 提供 `StitchImagesIntent`，支持在「快捷指令」App 中传入多张图片直接后台拼接并输出长截图文件。
  - 提供 `StartLongScreenshotIntent` 与 `AppShortcutsProvider`，可一键绑定到操作按钮（Action Button）、轻点背面（Back Tap）或呼唤 Siri 启动。
- **智能去重与像素对齐**
  - 多波段一致性位移检测 + 1:1 垂直像素精细对齐，自动剔除重复帧、回弹帧及固定状态栏/导航栏/Home Indicator。
  - 保留 Display P3 广色域与自动 EXIF 方向校正。
- **相册多图拼接、编辑与低内存预览**
  - 支持从相册选择多张截图，在预览页底部缩略图胶片栏直接拖动排序并实时重拼。
  - 预览页内置 **TiledLongImageView**（超 `4000px` 自动按 `2048px` 切片异步渲染至 `LazyVStack`），大幅降低超长图浏览内存峰值。
  - 预览页右上角菜单支持 **头尾裁剪**（实时裁切线预览）与 **隐私打码**（手指拖拽框选区域应用马赛克遮挡，支持撤销与清空）。
- **极简三栏界面**
  - **长截屏 / 历史 / 设置**，历史列表支持格式筛选、占用空间统计、整行点击预览与快速删除；预览页支持一键保存相册、复制、分享与超长图分段导出（附带触觉反馈）。
  - 保存相册累计 3 次后轻量触发 StoreKit `requestReview()` 好评引导。
- **多语言、外观与使用演示**
  - 内置 `String Catalog (*.xcstrings)`，完整支持 **10 种全球通用语言**：简体中文 (`zh-Hans`)、繁體中文 (`zh-Hant`)、English (`en`)、日本語 (`ja`)、한국어 (`ko`)、Français (`fr`)、Deutsch (`de`)、Español (`es`)、Português (`pt-BR`)、Русский (`ru`)，并可在 iOS **设置 → LongShot → 语言** 中单独切换。
  - 支持跟随系统 / 浅色 / 深色主题切换。
  - 「设置 → 关于」动态读取版本号，内置使用步骤演示视频及 GitHub Issue 反馈入口。

---

## 目录结构

```text
longshot-ios/
├── project.yml                                  # XcodeGen 工程描述文件（一键生成 .xcodeproj）
├── Config/                                      # 各 Target 的 Info.plist 与 Entitlements
├── Shared/                                      # 多 Target 共享核心源码
│   ├── Core/
│   │   ├── AppConstants.swift                   # App Group / Bundle ID / Darwin 通知 / URL Scheme
│   │   ├── StitchModels.swift                   # 数据模型与默认参数
│   │   └── DarwinNotifier.swift                 # 跨进程通知封装
│   ├── Storage/
│   │   └── AppGroupStore.swift                  # 共享容器帧缓存、状态、历史与配置持久化
│   ├── Stitching/
│   │   ├── OverlapDetector.swift                # 多波段灰度签名与垂直重叠检测
│   │   └── ImageStitcher.swift                  # 纵向拼接与 PNG/JPEG/HEIC 编码引擎
│   ├── Intents/
│   │   └── LaunchControlIntents.swift           # 控制中心按钮 Intent
│   └── Resources/
│       ├── Localizable.xcstrings                # 四语言共享本地化目录
│       └── PrivacyInfo.xcprivacy                # App Store 隐私清单（Required Reason API）
├── LongShotBroadcastExtension/                  # ReplayKit 录屏广播上传扩展（< 50MB 内存优化）
│   ├── InfoPlist.xcstrings                      # 扩展名多语言
│   └── SampleHandler.swift                      # 帧采集与内存水位保护
├── LongShotControlExtension/                    # iOS 18 下拉控制中心扩展（ControlWidget）
│   ├── InfoPlist.xcstrings                      # 扩展名多语言
│   └── LongShotControlBundle.swift
├── LongShotApp/                                 # 主 App（SwiftUI）
│   ├── LongShotApp.swift
│   ├── InfoPlist.xcstrings                      # 应用名与相册权限描述多语言
│   ├── Assets.xcassets/                         # 浅色/深色 AppIcon 与 AccentColor
│   ├── Intents/
│   │   └── StitchImagesIntent.swift             # 快捷指令后台拼图 & AppShortcutsProvider
│   ├── Resources/
│   │   └── longshot-usage-guide.mp4             # 内置使用步骤演示视频
│   ├── Components/
│   │   ├── BroadcastPickerButton.swift          # RPSystemBroadcastPickerView 封装
│   │   └── TiledLongImageView.swift             # 超长图切片低内存预览组件
│   ├── Services/
│   │   ├── AppState.swift                       # 全局状态、跨进程监听、拼接流程协调
│   │   ├── ThumbnailCache.swift                 # 异步缩略图缓存
│   │   └── PhotoLibraryService.swift            # 保存到相册封装
│   └── Views/
│       ├── RootView.swift
│       ├── HomeView.swift                       # 首页与控制中心指引弹窗
│       ├── PreviewEditorView.swift              # 切片预览、缩略图拖拽排序、导出与好评引导
│       ├── ImageEditToolsView.swift             # 头尾裁剪与隐私马赛克打码编辑面板
│       ├── HistoryView.swift                    # 历史记录、格式筛选与空间统计
│       ├── ImageReorderView.swift
│       └── SettingsView.swift                   # 外观、输出、动态版本号、关于与使用步骤视频
├── Tests/
│   └── OverlapAndStitchTests.swift              # 重叠检测、去重与拼接单元测试
└── .github/workflows/ios-build.yml              # GitHub Actions macOS 自动构建校验
```

---

## 技术实现亮点

### ReplayKit + App Group 离线架构
iOS 沙盒禁止普通 App 后台读取其他 App 屏幕。本项目使用合规的系统方案：
- `LongShotBroadcastExtension` 继承 `RPBroadcastSampleHandler` 接收录屏视频帧；
- 每帧在 `autoreleasepool` 中降采样分析，自动跳过静止/重复/回弹帧，仅将有效滚动帧落盘至 App Group（`group.com.example.longshot`），严格控制在系统扩展内存上限内；
- 停止录屏后通过 `DarwinNotifier` 通知主 App 并发送本地通知，回到 App 后自动完成拼接。

### 隐私与零联网
- 应用内不包含任何网络请求 API，所有截图分析、拼接、历史记录与导出均在设备本地完成。
- 已包含 `PrivacyInfo.xcprivacy` 隐私清单，声明 `UserDefaults`（`CA92.1` / `1C8F.1`）及文件时间戳（`C617.1`）等 Required Reason API，符合 App Store 上架规范。

---

## 在 macOS / Xcode 上构建与运行

1. 安装 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 并生成工程：
   ```bash
   brew install xcodegen
   xcodegen generate
   open LongShot.xcodeproj
   ```
2. 在 Xcode 中选中三个 Target（`LongShotApp`、`LongShotBroadcastExtension`、`LongShotControlExtension`）：
   - 在 **Signing & Capabilities** 中选择你的 Apple Developer **Team**；
   - 如需修改 Bundle ID，请同步更新：
     - `project.yml` 中各 target 的 `PRODUCT_BUNDLE_IDENTIFIER`
     - `Shared/Core/AppConstants.swift` 中的 `appGroupID` 与各 bundle ID
     - `Config/*.entitlements` 中的 `com.apple.security.application-groups`
3. 连接 iPhone（iOS 18.0+）运行 `LongShotApp`（ReplayKit 录屏广播扩展仅在真机完整可用）。

## 反馈与建议

如遇问题或有功能建议，欢迎前往 [GitHub Issues](https://github.com/Mrooze-zeng/longshot-ios/issues/new) 提交。
