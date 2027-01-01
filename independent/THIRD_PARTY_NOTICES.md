# 第三方来源与变更

H6Link 独立版使用 GPL-3.0-or-later。共享 CarLife 输出代码来自本工作区。

## tds-car-kit

- 项目为 https://github.com/thomasdye12/tds-car-kit
- 固定提交为 d383a1b3b89b6af61a4f4ef7a9bce60a77a05055
- 源码保存在 vendor/tds-car-kit，原始 LICENSE 和 THIRD_PARTY_NOTICES.txt 随包保留。
- 接入文件列表由 build_carplay.py 的 APP_FILES 与 sources() 定义。未编译上游应用入口、浏览器显示和接收页面。
- 修改 NativeReceiver 与 CarPlayMediaSession 的 PCM 回调，保留流类别供 H6 混音。
- 0.4.10 本机模式恢复固定上游的 AirPlay/TDS Bonjour 公布及 CarPlayControlBrowser 浏览，并在 Info.plist 声明控制服务类型。CarPlayControlBrowser 增加浏览器实例隔离、状态回报与停止清理，诊断只记录服务数量，不枚举附近端点。SameDeviceProbe 增加会话请求序号与链路累计 ACK 的只读诊断，ACK 不作为认证或会话成功依据；NativeReceiver 记录普通网络等待与失败。现有认证、配对、加密及会话消息字段未修改。该版本用于连接验证，尚未确认解决实机无回连。
- 0.4.9 修改 SameDeviceProbe 的控制连接超时，从首次会话请求开始计时，提供独立超时回调；ReceiverConfiguration 增加本地回环请求策略，回环只允许 127.0.0.1 且省略 Wi-Fi 配置。H6Link 适配器仅在本机模式无 TCP 回连时清理旧会话并回退一次。NativeReceiver 绑定排队回调至原接收代次，旧连接状态回调先检查所属代次。新增真实连接阶段与路径诊断；回退兼容性仍待实机确认。
- 0.4.8 为 ReceiverConfiguration 增加仅本机生效的后台音频渲染选择，NativeReceiver 传给 CarPlayMediaSession；本机显示模式关闭原静音渲染，使用 H6AudioOutput 单引擎混音。NativeReceiver 停止可回调完成，供模式切换等待旧音频清理。H6Link 的 SoftwareVideo 增加不创建编码器的画布路径，复用原 FFmpeg 解码和缩放。后台音频操作共用串行队列，以保证两模式的停止与启动顺序。
- NativeReceiver 保留原有主线程视频回调的溢出保护。0.3.4 增加直接送入线程安全压缩输入队列的回调，H6Link 使用此路径，积压时等待关键帧并有限重建会话。
- 0.3.1 将 NativeReceiver 的配对身份初始化与 Bonjour 广播开关分离，直连 iAP2 也执行原有配对流程。控制协商失败向应用回调。配对算法和认证校验保持原样。
- CarPlayAudio 增加外部 PCM 输出模式，关闭手机本机播放。
- 0.3.2 修复外部 PCM 模式在反馈定时器中访问未接入引擎的 AVAudioPlayerNode 导致的异常。仅本机播放且引擎已启动时读取播放时钟，外部输出模式停止时跳过本机播放节点操作。
- 0.3.3 为外部 PCM 模式增加可选后台音频渲染。将真实收到的 PCM 接入静音播放节点，使用可混音的播放会话，USB 转发先于本机队列限制执行。外部输出反馈继续省略本机播放时间。渲染失败保留 USB 转发。CarPlayMediaSession 开启该选项。
- 0.3.4 将可选后台音频图移至 H6Link 自有 BackgroundAudio 独立队列，收到 PCM 后创建并激活，外部模式构造时不再接入本机音频图。外部反馈直接返回固定格式信息，避免同步等待音频队列。CarPlayMediaSession 增加音频 SETUP 耗时记录。
- 本版关闭麦克风上传。语音助手和通话输入尚未完成。
- H6Link 新增 CarPlaySource 适配器、Wi-Fi 参数界面与 CarLife 音频发送。
- 0.3.3 新增 H6Link 自有 CarPlayVideo 适配器，使用系统 VideoToolbox 解码并重新编码 Baseline 3.1 全关键帧视频，CoreImage 处理尺寸不一致。
- 0.3.4 为 CarPlayVideo 增加有界压缩输入、关键帧恢复、最新解码图像合并与有界主线程交付，转码最高 20 fps。
- 0.3.5 为 H6Link 自有 CarPlayVideo 增加视频会话与资源错误的有限重建、退避和关键帧等待。新增 VideoRecovery.h 共享运行时策略及可执行测试，CarPlaySource 与 Main 接入后台状态通知和返回前台恢复。未改动上游认证流程。
- 0.3.6 将 CarPlayInfo 的屏幕 maxFPS 改为 20，与 H6Link 输出上限一致。H6Link 自有 SoftwareVideo 替换旧主视频转换器，前后台沿用 CPU 编解码。CarLife 共享混音器增加连续媒体时间线与约 80 毫秒预缓冲。
- 0.3.7 在 H6Link 自有 SoftwareVideo 中增加全范围 YUV420 支持、有限范围输出转换、重置时解码器重开和格式错误诊断。FFmpeg 与 x264 源码和构建配置沿用 0.3.6。

上游 BigInt、PlayPort、DiPlay 等来源与许可见 vendor/tds-car-kit/THIRD_PARTY_NOTICES.txt，以及 ThirdParty/BigInt-LICENSE.md。

## CarLife 共享输出

0.3.9 修改 H6Link 自有 SoftwareVideo 编码参数与缩放实现，保留输入色彩标记，增加持续显示的格式诊断及合成画质对比测试。FFmpeg、x264 与上游接收库源码沿用此前版本，音频、触控、认证和密码实现均未修改。

0.3.8 修改本工作区 CarLifeOutput/Command.h 的版本检查，去掉对不透明报文头字节的零值限制。保留消息类型、长度、完整性和版本负载校验。CarLifeInput.h 注释同步修正，CarLifeSink 增加版本拒绝诊断，新增共享接收循环握手回归。未修改上游库、密码算法或认证校验。

## FFmpeg 与 x264

0.3.6 新增 FFmpeg 7.1.3 与 x264 stable 的固定归档源码，均位于 vendor/software-video。下载来源与归档 SHA-256 保存在 SOURCES.json。未修改这些库的源文件，编译参数由 tools/build_software_video.py 指定。

FFmpeg 仅启用 H.264 软件解码器与解析器，以及所需的 avcodec、avutil。关闭自动探测、硬件加速、网络、命令行程序与其他编解码器。此配置使用 LGPL，原始各版本许可文件随源码保留，IPA 附带 Licenses/FFmpeg-COPYING.*。

x264 编译为 8 位 4比2比0 静态编码库，iOS 使用 ARM64 汇编优化。其 GPL-2.0-or-later 许可保存在 vendor/software-video/x264/COPYING，IPA 附带 Licenses/x264-COPYING。应用整体继续采用 GPL-3.0-or-later，匹配的完整第三方源码随源码归档提供。软件库编译命令、生成配置与静态库哈希记录在构建报告中。

## 本地认证材料

本地构建读取用户提供的 Identity 文件，用于正常认证。认证材料不属于开源源码归档。生成的本地 IPA 包含这些材料，请保留用于自己的设备测试。代码许可不代表拥有第三方身份材料的公开分发权。

本应用具有自己的入口和 Bundle ID，运行时不启动或依赖 CarMode 应用。

## 0.4.0 变更

H6Link 自有 Main.m 改为四页 UIKit 界面，新增 Settings 与 H6Journal，提供持久化的有界视频参数、四档音频预缓冲、驾驶位、前台亮屏和诊断分享。SoftwareVideo 包装 C 支持连接前配置 fps、CRF、VBV，默认保持 0.3.9。CarLifeSink 增加公开车机元数据解析，CommandFrame 缓存改为 4096 字节，音频混音器增加可选预缓冲字段，零值保持旧默认。LegacyMain.inc 与 LegacyCarLifeSink.inc 保存旧无 SDK USB 测试入口。未修改第三方密码、认证或配对实现。

HeadUnitInfo.h 为自行实现的有界 Protobuf 字段解析。字段编号参考 CarProjection 的 CarlifeDeviceInfoProto.proto，仅使用事实性的字段对应关系，不包含其解析代码。参考来源为 https://github.com/aa112901/CarProjection/blob/master/app/src/main/proto/CarlifeDeviceInfoProto.proto 。忽略序列号、令牌与蓝牙标识字段。

## 0.4.1 变更

新增自有 PreviewView、PreviewGeometry 与 PreviewPixels，实现前台实时预览、等比例坐标映射与单指手势。SoftwareVideo C 包装层从已准备输出画布复制 RGBA，Swift 包装层增加最高 10 fps、单张有界预览交付。CarPlaySource 增加预览回调和本地与车机触摸归属处理，Main 在连接页增加预览与开关。未更改第三方编解码库、接收库或认证、配对及密码实现。

## 0.4.2 变更

新增自有 WiFiCredentials，通过系统 Security.framework 的标准钥匙串 API 保存 Wi-Fi 名称与密码。新增自有 LaunchPolicy 与可执行测试，为冷启动连接提供进程内一次性控制。Main 增加自动保存、手动保存、保存结果提示和默认关闭的启动自动连接开关，Settings 保存该开关。不改变既有媒体、后台与触控实现，第三方接收库及编解码源码保持 0.4.1。未修改认证、配对或密码算法。

## 0.4.5 方向盘媒体键

修改 CarPlayInfo 为原触摸屏增加独立 Consumer HID 设备；NativeReceiver 与 CarPlayMediaSession 增加当前媒体上下曲事件发送及按下、释放配对，沿用现有事件通道。H6Link 自有 MediaKeys.h 定义 HID 布局及 CarLife SEEK_ADD/SEEK_SUB 映射。按键数值参考百度车载示例 CommonParams.java（https://github.com/674809/carlife/blob/master/CarLife-Android-Vehicle/src/com/baidu/carlifevehicle/CommonParams.java），仅参考协议常量，自行实现映射。

## 0.4.7 音频输出

新增自有 AudioOutput 独立串行输出队列。CarPlaySource 通过按接收器代际隔离的 PCM relay 直接交接数据，CarLifeSink 交由新队列混音与写入。共享 CarLifeOutput/Media.h 增加可选的实际样本预缓冲、短缺粮静音、积压裁旧、接缝过渡和有界输出节奏，未启用该模式的旧路径保持原策略。上游 CarPlayAudio.swift 仅在外部 PCM 输出分支增加每 5 秒接收健康日志。新增生产混音器的可执行模拟回归；第三方编解码源码保持此前版本，认证、配对和密码实现未修改。
