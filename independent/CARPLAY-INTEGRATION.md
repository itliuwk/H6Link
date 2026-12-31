# 独立 CarPlay 音画接入调查

## CarMode 检查后的更新

用户提供 CarMode 6.5 IPA 后，已通过随包来源声明和主程序符号找到 CarWithin、tds-car-kit 的公开 iOS 实现，包含同机配件传输、接收会话、视频和音频模块。此前仅核对 OpenXPlay 组织，调查范围不足。最新结论见 [CarMode CarPlay 核对报告](CARMODE-CARPLAY-FINDINGS.md)。

0.3.0 已接入固定版本 tds-car-kit，完成 Swift 与 Objective-C 跨编译、H.264 媒体回调、PCM 混音输出和触控回传。完整应用已在 Windows 构建为 iOS ARM64。私有 CoreAccessories 接口、正常认证以及实际车机音画仍待真机验证。构建方法见 BUILD-CARPLAY.md，验收见 DEVICE-TEST-0.3.0.md。以下 OpenXPlay 核对记录作为此前调查保留。

## 已具备的基础

0.2.1 的用户实车日志确认独立 CarLife 六路连接、视频协商及触控报文解析。0.2.0 用户照片已确认车机能够显示测试视频。0.2.1 独立版未包含 CarPlay 接收实现，`ios/ProjectionSource.h` 接到的是 `H6TestSource`。

历史 `CarMode-H6-0.16-source/Bridge.m` 通过 CarMode 的本地 8787 HTTP/WebSocket 接收视频、音频和会话状态。将该适配器移入独立 App 仍需要 CarMode，无法完成用户要求的独立接收目标。本次未将该适配器接回独立 App。

## 本轮公开资料核对

此前 OpenXPlay 调查读取了下列公开 README 和 GitHub 仓库清单，当时未下载接收实现代码。

- [OpenXPlay 中文说明](https://github.com/OpenXPlay/OpenXPlay/blob/main/README-zh.md) 将 iPhone 直连标为公测，另列 Android/Linux 中继路线。
- [OpenXPlay Relay](https://github.com/OpenXPlay/OpenXPlay-Relay) 公开说明 Android 接收通过 DiPlay 实现，Linux 接收位于 Rust 工作区。其 README 明确仓库不包含 Apple 配件 MFi 身份，运行需要使用者提供。该要求属于所述中继实现，不能由此直接推定 iPhone 直连实现的具体认证机制。
- [Relay 文件树](https://github.com/OpenXPlay/OpenXPlay-Relay/tree/dc51885f99fe5bd75d2a593c9d1b91f9b4649757/rust) 的本次核对提交为 `dc51885f99fe5bd75d2a593c9d1b91f9b4649757`，包含 `carplay-iap2`、`carplay-airplay`、`direlay-linux`，没有看到 iOS 宿主工程。
- [OpenXPlay Stream](https://github.com/OpenXPlay/OpenXPlay-Stream) 提供媒体模型和车机输出，README 将 CarPlay 输入归于 Relay。
- [组织公开仓库](https://github.com/orgs/OpenXPlay/repositories) 本次列出 OpenXPlay、DiPlay、Relay、Stream、Hardware、Web-Plugins、Flasher，未发现独立 iOS 接收源码仓库。公开清单只能说明本轮未找到，无法证明其他位置不存在源码或接口。

## 当前依赖

下一项核心验证是同一部 iPhone 内能否建立真实 CarPlay 接收会话，以及所需的系统接口、配件身份或运行权限。Android/Linux 上的跨设备接收实现提供参考，尚不能证明可以直接在普通 iOS 应用内接收本机 CarPlay。

目前已将 tds-car-kit 的同机接收源码接入并构建到 H6Link 0.3.0。测试视频、CarLife 触控与编译通过各自只覆盖对应环节，真实 CarPlay 音画效果仍需真机验证。

## 集成验证顺序

1. 建立独立接收会话的最小验证程序，能够报告系统接口、会话状态及明确的失败原因。先验证现有有效身份与正常认证接口，不包含身份伪造或认证绕过。
2. 在实际会话建立后，将真实 H.264 access unit 传入独立媒体输入对象，保持 CarLife 输出与触控基线。使用真实导航画面的车机首帧作为视频接入验收。
3. 接入真实音频格式与流标识，复用共享 PCM 处理和现有音频输出经验，验证导航播报、媒体混音和音画同步。
4. 将车机触控从测试源回传到真实会话，处理暂停、重连、输入队列及后台限制。

截至 0.3.0，已完成源码接入和主机构建，包含独立接收程序、视频转发、音频混音和触控回传。尚未取得本版 iPhone 与 H6 联合真机测试结果。
