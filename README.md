# 新星播放器 Nova Player

一款免费、无 VIP、无广告的全平台媒体播放器，功能持续完善中。

## 平台

一套 Flutter 代码覆盖 **Windows / macOS / Linux / Android / iOS / Web**。
播放核心为 libmpv（经 media_kit），各平台解码行为一致，支持绝大多数容器与编码、硬解、字幕（libass）与 Shader。

## 当前版本 v0.2.0 已实现

- 打开本地文件（多选）、打开文件夹（递归扫描）、打开 URL（http/https/rtsp/rtmp/udp/ftp/smb/m3u8 等）
- 播放列表（添加/移除/跳转）、历史记录、断点续播（播完自动从头）
- 播放/暂停、上一曲/下一曲、进度拖动、±10 秒、双击左右半屏快进快退
- 倍速 0.1–10.0x、音量/静音、循环模式（关/列表/单曲）、随机播放
- 音轨切换、字幕切换、关闭字幕、加载外挂字幕、同名字幕自动加载、字幕样式（字号/颜色/描边/位置）、字幕/音频延迟调节
- A-B 循环、逐帧前进/后退、画面比例切换、画面旋转、亮度/对比度/饱和度
- 硬件解码开关、全屏、键盘快捷键（空格/方向键/F/M/逗号句号/中括号）
- 深色主题，宽屏侧边栏 / 窄屏抽屉自适应
- 全部数据只存本机，无账号、无付费墙

## 运行与构建

环境：Flutter 3.50.4（Dart 3.14.4）。

```bash
cd app
flutter pub get
flutter run            # 当前设备
flutter build windows  # Windows（需在 Windows 上构建）
flutter build macos    # macOS（需在 macOS 上构建）
flutter build linux    # Linux（需 libmpv-dev + GTK3 开发包）
flutter build apk      # Android
flutter build ios      # iOS（需在 macOS 上构建）
flutter build web      # Web
```

Linux 额外依赖：`sudo apt install libmpv-dev mpv libgtk-3-dev`。

## 文档

- [架构说明](docs/ARCHITECTURE.md)
- [功能路线图](docs/ROADMAP.md)

## 许可证注意

libmpv/FFmpeg 的 LGPL/GPL 义务随分发方式而定，正式发布前需做许可证清单核对；杜比/DTS 等商标与专利授权不包含在本项目内。

## CI/CD（GitHub Actions）

- **CI**（`.github/workflows/ci.yml`）：每次 push / PR 到 `main` 自动跑 `flutter analyze` + 单元测试。
- **CD**（`.github/workflows/release.yml`）：推送版本标签自动打包六端并发布 GitHub Release；也可手动触发只打包不发布。

```bash
git tag v0.1.0
git push origin v0.1.0   # 触发六端打包 + Release
```

产物：Android APK/AAB、Windows zip、Linux tar.gz、macOS zip、iOS 未签名 zip、Web zip。
注意：Android 包目前用 debug 签名，iOS/macOS 包未签名，正式分发前需配置各自的签名证书。

仓库不保存二进制图标与 `gradle-wrapper.jar`：图标由 `scripts/generate_icons.py` 在 CI 构建前生成（本地克隆后先跑一次），wrapper jar 由 CI 从 Gradle 官方仓库按版本恢复。
