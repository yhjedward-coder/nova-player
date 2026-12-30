# 架构说明

## 选型结论

**Flutter 3.50 + media_kit（libmpv）**，一套 Dart 代码覆盖 Windows / macOS / Linux / Android / iOS / Web。

为什么不用其他方案：

| 方案 | 问题 |
|---|---|
| Qt6/QML + libmpv | 桌面强，但 Android/iOS 体验与上架成本高，移动端等于重写 |
| Tauri/Electron + mpv | 视频嵌入、HDR、全屏、硬解零拷贝都别扭，移动端更弱 |
| React Native + 原生播放器 | 各平台播放器行为不一致，桌面支持差 |
| Kotlin Multiplatform | 桌面走 JVM，视频层每平台单独接，工作量大 |
| **Flutter + media_kit** | UI 一套、播放核心一套（libmpv），六端一致；代价是 HDR 直通、BT、DLNA 等需补原生模块 |

## 分层

```
┌─────────────────────────────────────────────┐
│ UI 层（Flutter / Material 3 深色主题）        │
│  PlayerPage：舞台 + 控制条 + 列表/历史侧栏    │
├─────────────────────────────────────────────┤
│ 业务层（纯 Dart，平台无关）                    │
│  models.dart  媒体识别 / 标题 / 历史条目      │
│  store.dart   历史 / 续播 / 偏好（本机存储）   │
├─────────────────────────────────────────────┤
│ 平台适配层（条件导入，隔离平台差异）            │
│  mpv.dart        libmpv 属性/命令（Web 为空） │
│  fullscreen.dart 桌面窗口 / 移动沉浸式        │
│  scan_folder.dart 文件夹递归扫描（Web 为空）   │
├─────────────────────────────────────────────┤
│ 播放核心 media_kit → libmpv + FFmpeg          │
│  解封装 / 硬解 / libass 字幕 / Shader / 同步  │
└─────────────────────────────────────────────┘
```

关键原则：

1. **平台差异只进适配层**，业务与 UI 不写 `Platform.isX` 分支（条件导入除外）。
2. **libmpv 属性直通**：media_kit 没封装的能力（hwdec、ab-loop、sub-delay、亮度对比度、逐帧）通过 `setMpvProperty` / `mpvCommand` 调用 mpv 属性与命令，后续插帧、Shader、HDR 色调映射都走这条路。
3. **无账号、无服务端依赖**：历史与设置只存本机；后续云盘/弹幕/字幕源都做成可选模块，不绑核心。
4. **插件沙箱化**（规划）：不照搬恒星的任意 Python 执行；只开放地址解析、字幕源、弹幕源三类接口，带权限声明。

## 目录

```
nova-player/
├── README.md
├── docs/            架构与路线图
└── app/             Flutter 工程
    ├── lib/
    │   ├── main.dart
    │   └── src/     models / store / player_page / 平台适配
    ├── android/ ios/ linux/ macos/ windows/ web/
    └── test/
```
