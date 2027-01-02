# H6Link | 2018 款蓝标哈弗 H6 运动版

H6Link 的当前开发入口是 [独立 iOS 应用](independent/README.md)：接收同机 CarPlay 音画，通过 USB CarLife 输出到原车车机，也支持直接在手机上显示与播放。当前版本 **0.4.18（build 31）**，Bundle ID 为 `org.h6link.independent`，最低 iOS 16.4，ARM64 安装包需自行签名。请在停车时操作和测试。

## 当前版本

0.4.18 修复底部导航选中项叠加两层底色的问题，只保留一层绿色胶囊，并保留图标、文字及 VoiceOver 选中提示。底部悬浮玻璃导航仅有“连接、设置、诊断”三项；旧“车机”页面已移除，有线车机连接及诊断信息继续保留。音频、连接、视频与等比例全屏源码沿用 0.4.17。

用户已在 0.4.16 阶段反馈整体自测正常，此后仅调整导航。0.4.18 已完成 ARM64 交叉编译、界面源码检查与安装包/源码归档校验，导航实际外观仍待 iPhone 安装确认，见 [本版验收说明](independent/DEVICE-TEST-0.4.18.md)。

## 已有功能

| 功能 | 当前行为 |
| --- | --- |
| 有线车机 | 接收 CarPlay 后，经 USB 六路 CarLife 通道输出音画并接收车机触控；视频为 1280×720，最高 20 fps |
| 本机 CarPlay | 无需 USB 或车机，在手机上解码显示 1280×720 HD 画面并播放声音，最高跟随 10/15/20 fps 设置；不执行车机视频编码 |
| 预览与全屏 | 有线手机预览最高 10 fps；支持单指点击、长按、拖动和滑动。全屏进入系统横屏，安全区内等比例显示，左侧单独留出关闭区域，避让灵动岛与 CarPlay 侧栏 |
| 方向盘切歌 | 将车机上一曲、下一曲映射到 CarPlay 媒体按键，用户已验证；实际响应由 iOS 与播放器决定 |
| Wi-Fi 配置 | 钥匙串保存草稿和最多 64 条网络；同名覆盖、点选填充、逐条删除；不会自动切换系统网络 |
| 画质与启动 | 流畅、均衡、高清及自定义参数；默认高清 20 fps、CRF18、VBV14 Mbps，音频预缓冲 80 ms；启动自动连接默认关闭 |
| 诊断 | 复制摘要或通过系统分享面板导出 TXT，记录连接、音频路由及信号统计；IP/MAC 脱敏，不保存 Wi-Fi 密码、身份材料或音视频内容 |

两种模式均需可用 Wi-Fi 或个人热点。本机模式不代表完全离线运行；同机 CarPlay 依赖系统能力、CoreAccessories 私有接口及签名环境。未实现麦克风上行、Siri/通话输入、录像、多指操作或严格音画同步，后台持续运行仍受 iOS 调度。

## 安装与使用

1. 自行签名并安装 `H6Link-0.4.18-carplay-unsigned.ipa`。覆盖升级时沿用相同 Bundle ID 和签名/钥匙串访问环境，环境改变可能需要重新输入 Wi-Fi。
2. 先让手机接入可用 Wi-Fi 或个人热点，在“设置”填写网络名称、密码与信道。输入自动保存草稿，点击“保存 Wi-Fi”才加入列表；点击已保存条目只填充，不自动连接。
3. 选择“有线车机”或“本机 CarPlay”。有线模式需用数据线连接原车 USB 并打开车机 CarLife；本机模式无需 USB。
4. 在“连接”页开始连接，收到画面后可触控或进入横屏全屏。切页复用现有会话；关闭预览、切页或进入后台会暂停手机画面生成。
5. 切换模式或修改连接参数前先停止，等待清理完成。连接失败也需先停止才能切换；排障时在开始下一次连接前导出本次诊断。

启用“启动时自动开始连接”后，下次冷启动按上次模式与配置尝试一次，失败或切回前台不会无限重试。详细操作和参数见 [独立版说明](independent/README.md)。

## 工程与构建

| 路径 | 用途 |
| --- | --- |
| [independent/](independent/README.md) | 当前 iOS 应用、构建工具、测试资源与第三方完整源码及许可 |
| `independent/ios/` | 三页界面、接收适配、音频输出、软件视频与全屏实现 |
| `independent/carlife-core/` | Rust 协议核心，属于根目录 Cargo workspace |
| `CarLifeOutput/` | 共享协议与媒体头文件 |
| `independent/tools/` | 构建辅助、协议/音视频/界面接线检查与源码打包工具 |
| `independent/dist/` | 本地 IPA、匹配源码 ZIP 与验证报告；不纳入 Git |
| `h6link.py`、`iphone_observe.py` | 早期 Windows 探测与 iOS Python 观察原型，说明保留在下文 |

正式应用使用 Python 3、Swift 5.10.1 Windows 工具链、iPhoneOS16.5 SDK 和 LLVM-MinGW，目标 ARM64 iOS 16.4。先按 [构建说明](independent/BUILD-CARPLAY.md) 准备工具链与本地身份资源，再从仓库根目录执行：

```powershell
cd independent
python tools/build_software_video.py
python build_carplay.py --identity-ipa "本地原始 IPA 的绝对路径"
python tools/package_source.py
python tools/verify_carplay_package.py
```

当前默认输出为 `independent/dist/H6Link-0.4.18-carplay-unsigned.ipa` 和 `independent/dist/H6Link-0.4.18-independent-source.zip`，版本统一读取 `independent/ios/Version.h`。`build.py` 是旧 USB 测试入口，正式 CarPlay 应用使用 `build_carplay.py`。本地调试及身份材料不纳入 Git，源码归档排除身份材料；第三方许可见 [THIRD_PARTY_NOTICES.md](independent/THIRD_PARTY_NOTICES.md)。

自动检查按修改范围执行，命令和依赖见 [验证说明](independent/README.md#验证)。Windows 的源码检查、主机模拟和交叉编译不能替代 iPhone/车机验收；版本对应的设备检查项见 `independent/DEVICE-TEST-*.md`。

## 早期 Windows 原型记录

以下保留早期调查过程，操作与结论仅适用于这些探测脚本。当时目标是确认手机能否接受 CarLife 连接并回应版本请求，Windows 原型本身不负责投屏。后续独立版已实现音画输出，不能将本节的原型能力视为当前 iOS 应用的功能范围。

用户此前已确认独立版六路 CarLife 连接与测试画面显示，0.2.1 日志确认 226 条触控全部解析成功。

### 实测记录

同一台 Windows 电脑经苹果移动设备服务连接 iPhone 16。手机型号、系统版本 27.3、前台应用与车机表现由车主提供，程序不读取应用列表和系统版本。车主已确认原车能直接使用百度 CarLife，第三方应用在车上一直等待连接。

| 手机场景 | 电脑通过 USB 观察到的结果 |
|---|---|
| 百度 CarLife 首轮 | 7240 接通后主动断开，7210、7200 拒绝。随后两次尝试 7240 均被拒绝。 |
| 百度 CarLife 彻底退出并重开 | 依次接通 7240、8240、9240、9241、9242、9340。发出 CarLife 1.0 请求，收到 0x00010002，匹配状态为 1。 |

此次未做所有应用退出的空白对照。电脑可判断连接和协议应答，无法确认手机端进程归属。第三方应用可能需要特定输出模式、车机触发或另一种传输通道。实车连接方式仍待验证。

### Windows 复测

1. 双击 Start.cmd。压缩包需先完整解压。使用现有 Python 3、Tk 和 Apple Mobile Device Service，无需额外 Python 包。
2. 解锁 iPhone 并用数据线直连电脑，只保留一台苹果移动设备。彻底退出所有车联应用，点“全部退出”做空白对照。按钮只给记录命名，不会启动或关闭应用。
3. 一次只打开一个应用。百度保持前台，第三方如果有“有线 CarLife 输出”就启用。界面就绪后点同名按钮一次，保留默认六路测试。每次复测前先从后台划掉再打开，避免上轮断开影响下一轮。
4. 点击“保存本次对照记录”。文本保存在程序目录，包含时间、手动选择的场景和连接结果，不记录设备序列号，不上传数据。工具完成请求后立即断开，手机可能短暂显示连接提示。

若空白对照能接通，不能直接把结果归给某个应用。若百度也拒绝，先重开百度、保持解锁并重新插线。若百度成功而第三方始终拒绝，优先查第三方应用的输出模式和启动条件。

### 自研手机端实验

iphone_observe.py 是独立 Python 3 源文件，不能作为 IPA 安装。需要在支持 socket、select 和回环监听的 iOS Python 运行环境内打开。还没有在这部 iPhone 上执行。只在 127.0.0.1 监听，无法覆盖其他网卡及专用配件会话。

1. 彻底退出其他车联应用，先在电脑旁验证脚本。运行后保持前台，90 秒内将手机接上电脑，点“自研脚本”。默认观察模式打印各通道连接和首条命令，电脑端版本请求超时符合预期。
2. 若手机显示“收到 CarLife 1.0 版本请求”，可将开头的 REPLY_1_0 = False 改为 True，重新运行并点“自研脚本”。电脑应收到版本匹配回应。该模式只处理固定的 1.0 版本报文。
3. 实车首次测试请恢复 False，停车，拔掉盒子，进入原车 CarLife。重新运行脚本并保持前台，再插入百度能用的 USB 线。记下手机收到的连接、首条命令、是否跳转到百度及车机提示。脚本在 90 秒或 72 次连接后关闭。
4. 若收到 0x00018001，说明车机版本请求到达脚本。下一步再做版本回复、设备信息交换、视频初始化和测试画面。若仅收到连接，先看是否接齐六路。若电脑已验证而实车无请求，优先调查车机的 iPhone 连接模式和应用唤起条件。若电脑也接不通，先排查手机脚本的运行环境。

### 开发笔记

Windows 端只通过本机 127.0.0.1 的 27015 服务枚举 USB 设备并请求转发。默认按命令、视频、媒体音频、导航播报、语音和触控的顺序建立六路。7240 组已在本次电脑测试接通，另两组是参考实现中的候选配置，车机本地转发端口可能与手机端不同。

版本请求使用 8 字节大端命令头和 4 字节 Protobuf 数据。请求为 00 04 00 00 00 01 80 01 08 01 10 00。版本匹配回包的命令类型为 0x00010002，载荷为 08 01。没有校验后续音视频功能。

在本目录运行 python -B test_h6link.py -v 可做 9 项离线测试。参考百度 CarLife 公开车机代码的 674809/carlife 镜像，重点文件为 ConnectManager.java、UsbMuxdConnect.java、CommonParams.java、CarlifeCmdMessage.java 和 CarlifeProtocolVersionInfoManager.java。USB 转发消息格式参考 libimobiledevice/libusbmuxd 的 src/libusbmuxd.c。
