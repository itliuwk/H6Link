# OpenXPlay 参考范围

本次通过 GitHub API 和仓库 README 核对了以下公开资料。项目目前仅参考架构，没有复制 OpenXPlay 实现。

- https://github.com/OpenXPlay/OpenXPlay/blob/main/README-zh.md 介绍 iPhone 直连公测与 Android/Linux 中继两条路线。其列出的实现仓库没有 iOS App 源工程。
- https://github.com/OpenXPlay/OpenXPlay-Relay 的 README 明确 Android 接收依赖 DiPlay，Linux 接收实现位于 Rust 工作区，媒体经 Stream 输出。仓库不包含 MFi 配件身份，运行需要用户提供。
- Relay 主项目为 AGPL-3.0-only，并含署名条款。其说明 carplay-iap2、carplay-airplay 等来源于上游的部分为 GPL-3.0-only。若未来实际集成，需逐文件确认许可，保留来源并更新整体分发声明。
- README 将 MyLink/MyLife 描述为其自有连接方式，只有部分功能与部分车机的 CarLink/CarLife 兼容。

H6Link 保留实车验证过的 en4 IPv6、Bonjour 和六路 CarLife 输出。下一阶段是针对 iOS 平台验证独立 CarPlay 输入方案，不能从 Linux Rust 接收器的存在推断它已能在 iPhone 内运行。本版的 Rust 模块只处理 CarLife 命令，并非 CarPlay 接收器。

0.2.1 实车触控通过后再次核对了组织公开仓库、Relay README 与完整文件树。仍未发现可直接复用的 iPhone 直连宿主工程。具体来源、提交和后续验证边界见 [CarPlay 音画接入调查](CARPLAY-INTEGRATION.md)。
