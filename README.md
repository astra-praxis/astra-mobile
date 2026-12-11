# Astra Mobile

Astra 桌面端的手机客户端（开源）。扫描桌面端生成的二维码完成绑定，在手机上查看并参与 Astra 的 Agent 对话。

壳的理念：**薄**。扫码、保管设备密钥、全屏 WebView —— 对话界面由桌面端内置的手机页（`/m`）提供，随桌面端版本自动升级，客户端与桌面端之间不存在需要同步的 UI 副本。

## 功能

- 原生 chrome + WebView 仅渲染对话消息流（页面嵌入模式 `embed=1`）
- 左抽屉：历史会话搜索/列表 + 底部「用户」入口（设置 + 绑定信息）
- 原生输入条：消息直发或入 PC 队列；队列面板支持同会话内排序/删除
- 原生配置面板：思考开关/力度、模型来源（本地端口/提供者）、权限放权、本机名称
- 扫码绑定 / 粘贴链接绑定 / `astra://bind?url=...` 深链
- 可绑定多台桌面端：扫码即追加并切换，顶栏状态胶囊点开可一键切换，用户页可管理/删除
- 多台桌面端凭证管理（iOS Keychain 按 `host:port` 隔离存储，可随时删除）
- WebView 仅允许访问已绑定的桌面端，其余链接交给系统浏览器
- 支持局域网直连与服务器中继两种模式（绑定载荷格式相同）

## 构建（iOS）

要求：Xcode 15+、[XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```sh
brew install xcodegen
cd ios
xcodegen generate
open AstraMobile.xcodeproj
```

在 Xcode 中：Signing & Capabilities 选择你的 Team（免费 Apple ID 亦可真机调试，签名 7 天有效；付费开发者账号可 TestFlight 分发），选模拟器或真机 Cmd+R。

模拟器没有摄像头，可用「粘贴链接绑定」或深链方式测试。

## 协议

壳与桌面端「手机遥控桥」的契约见 [docs/BINDING_PROTOCOL.md](docs/BINDING_PROTOCOL.md)。

## Roadmap

- [x] R4.1 iOS 壳脚手架（SwiftUI + AVFoundation 扫码 + Keychain）
- [x] R4.1 原生 chrome（顶栏/抽屉/输入条/队列/配置 + 壳自持 WS）
- [ ] 编译验证与真机联调（需 Xcode 环境）
- [ ] R4.2 深链完善 + 多桌面凭证管理增强
- [ ] Android 壳（Kotlin + CameraX/ML Kit + Keystore）—— 目录已占位，选型见 [android/README.md](android/README.md)

## License

[MIT](LICENSE)
