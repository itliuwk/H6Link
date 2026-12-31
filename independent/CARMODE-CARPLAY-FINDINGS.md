# CarMode 6.5 的 CarPlay 音画实现核对

## 结论

可以借鉴，并已找到比单独检查 OpenXPlay 更直接的 iOS 来源。用户提供的 CarMode 6.5 IPA 包含本机配件接入、CarPlay 接收会话、视频和音频模块的文件名与 Swift 符号。随包声明列出了 CarWithin、tds-car-kit 和 PlayPort 等来源。公开源码中可核对相关实现，无需以还原整个 CarMode 二进制作为起点。

前一次调查只覆盖 OpenXPlay 组织，遗漏了 CarMode 随包声明中的 iOS 项目。此前“尚未找到同机接收源码入口”的状态已更新。0.3.0 后续开发已基于 tds-car-kit 完成接入和 ARM64 构建，真实设备会话与音画效果仍待验证。

## IPA 证据

- 文件为用户提供的 `CarMode-iOS-6.5优化Carlife和Carlink通道.ipa`，Bundle ID 为 `dev.carmode.ios`，版本 6.5，构建号 62。
- 共 35 个 ZIP 条目，未找到随包 Swift/Objective-C 源码及独立接收器 Framework。相关实现链接在主程序中，不能当作现成独立 SDK 直接链接到 H6Link。
- 主程序 Mach-O 的加密标记 `cryptid` 为 0。本轮只检查加载信息、可见字符串和符号，没有进行解密、反汇编或认证绕过。
- `THIRD_PARTY_NOTICES.txt` 明确列出 `ScreenStream.swift`、`CarPlayMediaSession.swift`、`CarPlayInfo.swift`、`AudioStream.swift` 和 `CarPlayAudio.swift`，并列出 CarWithin 与 PlayPort 来源。
- `SameDeviceProbe.swift`、`NativeReceiver.swift`、`CarPlayMediaSession.swift`、`ScreenStream.swift`、`CarPlayAudio.swift` 和 `AudioStream.swift` 的文件名均出现在主程序中。模块同名不意味着与上游某个版本逐字节一致。
- 包中存在 `Identity/` 认证文件。最初检查未读取这些资源。0.3.0 本地构建已按用户授权读取并打包至本地 IPA，没有写入源码树、报告或源码归档。上游声明明确将认证材料的分发权利与代码许可分开。

可复核的机器报告位于 `research/carmode-6.5/ipa-inspection.json`。检查工具为 `tools/inspect_carplay_ipa.py`，只写元数据，不导出二进制或认证文件。

## 可借鉴的组件

| 组件 | 已核对的职责 | H6Link 接入位置 |
| --- | --- | --- |
| DirectAccessoryTransport.m | 通过 CoreAccessories 的 ACCTransportClient 建立本机配件传输，检测类与方法是否可用 | 独立输入启动与停止 |
| SameDeviceProbe.swift | 组织本机配件会话、识别和启动请求，报告连接阶段 | 输入会话状态及失败诊断 |
| NativeReceiver.swift | 网络控制连接、接收会话生命周期、视频及 PCM 回调、触控入口 | 新的 H6ProjectionSource 实现 |
| CarPlayMediaSession.swift | 视频、音频、事件通道生命周期及触控回传 | 媒体会话适配层 |
| ScreenStream.swift | 经正常会话处理后输出 Annex B access unit | 已有 CarLife H.264 输入 |
| CarPlayAudio.swift | 音频接收、AAC/Opus/PCM 解码与 PCM 回调 | 待增加的音频输入及 CarLife 音频输出 |

tds-car-kit 的 `NativeReceiver` 提供 `onVideo(Data)` 和 `onPCM(AVAudioPCMBuffer)`。前者能与 H6Link 现有 Annex B 接口对接，后者还需要明确采样率、声道、采样表示、时间及混音类别，再接到 CarLife PCM 输出。CarWithin 的后续实现已有更多源状态和音频路由处理，应按文件比较后选定基线。

## 已定位的公开源码

### CarWithin

CarMode 声明引用了多个 CarWithin 版本，至少包括 v1.0.6、v1.1.2 和 v1.2.2。本轮核对 v1.2.2，对应提交 `8e8540a7aec043471036dbe278b2f613f44f833e`。这证明来源线索可追溯，不代表该版本等于 CarMode build 62 的全部对应源码。

- [CarWithin v1.2.2](https://github.com/xmz28/CarWithin/tree/8e8540a7aec043471036dbe278b2f613f44f833e)
- [NativeReceiver.swift](https://github.com/xmz28/CarWithin/blob/8e8540a7aec043471036dbe278b2f613f44f833e/App/NativeReceiver.swift)
- [CarPlayMediaSession.swift](https://github.com/xmz28/CarWithin/blob/8e8540a7aec043471036dbe278b2f613f44f833e/App/CarPlayMediaSession.swift)
- [CarPlayAudio.swift](https://github.com/xmz28/CarWithin/blob/8e8540a7aec043471036dbe278b2f613f44f833e/App/CarPlayAudio.swift)

README 明确描述 iPhone 通过虚拟配件与本机接收端建立 CarPlay 会话。组合程序按 AGPL-3.0-only 分发，原组件保留各自许可。

### tds-car-kit

CarMode 主程序包含指向该项目的 URL。CarWithin README 明确说明基于 tds-car-kit。本轮核对提交 `d383a1b3b89b6af61a4f4ef7a9bce60a77a05055`，该提交来自本次查询的公开 main 分支。

- [项目及构建说明](https://github.com/thomasdye12/tds-car-kit/tree/d383a1b3b89b6af61a4f4ef7a9bce60a77a05055)
- [本机配件传输](https://github.com/thomasdye12/tds-car-kit/blob/d383a1b3b89b6af61a4f4ef7a9bce60a77a05055/App/DirectAccessoryTransport.m)
- [视频输出](https://github.com/thomasdye12/tds-car-kit/blob/d383a1b3b89b6af61a4f4ef7a9bce60a77a05055/Sources/TDSCarKitCore/ScreenStream.swift)
- [音频接收与解码](https://github.com/thomasdye12/tds-car-kit/blob/d383a1b3b89b6af61a4f4ef7a9bce60a77a05055/App/CarPlayAudio.swift)

该项目声明 GPL-3.0-or-later。若后续移植，只纳入需要的文件及依赖，保留来源、许可和变更说明，并按实际组合处理分发义务。

## 实施约束

1. 目前 H6Link 在 Windows 上构建 Objective-C 和 C。所找到的接收实现主要为 Swift，依赖 CryptoKit、Network、AVFoundation 和 Objective-C 桥接。上游标准构建要求 macOS、Xcode 与 iOS SDK，后续开发在 Windows 上只读解包官方 Swift 5.10.1，结合 iOS SDK 实现 ARM64 跨编译。完整构建配置见 BUILD-CARPLAY.md。
2. 同机入口使用 CoreAccessories 私有 API。它提供具体实现路径，仍需在用户的 iOS 版本与签名环境验证接口、端点和实际会话。暂不声称所有系统版本兼容，也不声称满足 App Store 审核要求。
3. 正常会话需要有效的认证材料。源码开源不自动授予 IPA 内身份材料的再分发权，本轮不把私钥放入研究报告或独立版源码。
4. CarPlay 本机接收使用的 Wi-Fi/IP 路径和 H6 的 USB en4 输出路径需要并行验证。发现 iOS 实现不等于已证明仅靠 USB 网卡即可启动同机会话。

## 对独立开发的影响

0.3.0 已围绕上述 tds-car-kit 公开源码完成接收模块集成，保留 H6Link 已实测的 CarLife 输出，并加入 PCM 和触控回传。源码来源与修改清单见 THIRD_PARTY_NOTICES.md。

最初阶段完成 IPA 检查和公开源码核对。后续 0.3.0 已完成接收代码移植与新 IPA 构建，仍未验证真实设备上的 CarPlay 音画。0.2.1 原有发布包保持不变。
