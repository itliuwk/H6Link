# CarPlay 构建记录

## 工具链

本机采用以下组合完成 Windows 到 iOS ARM64 的编译。

| 项目 | 版本与来源 |
| --- | --- |
| Python | 3.15，本机现有 |
| Swift | 官方 Windows 5.10.1 RELEASE |
| LLVM | LLVM-MinGW 20261215，clang-23 与 ld.lld |
| iOS SDK | Theos iPhoneOS16.5.sdk，SDK 内 Swift 接口版本为 Apple Swift 5.8 |
| 接收源码 | tds-car-kit d383a1b3b89b6af61a4f4ef7a9bce60a77a05055 |

官方工具链下载地址为 https://download.swift.org/swift-5.10.1-release/windows10/swift-5.10.1-RELEASE/swift-5.10.1-RELEASE-windows10.exe 。本机采用只读解包方式，未运行安装程序。WiX CAB 使用 7-Zip 解包，再依据 MSI 的 File、Component、Directory 表恢复相对路径。Swift 编译器需要其运行时 DLL 位于可查找路径。

SDK 来源为 https://github.com/theos/sdks/releases/download/master-146e41f/iPhoneOS16.5.sdk.tar.xz 。在 Windows 解包时，将 SDK 内部文件符号链接复制为目标文件内容，保留原目录结构。

本机默认目录为系统 TEMP 下的 H6Link-swift-build。Swift 位于 toolchain/Toolchains/5.10.1+Asserts/usr，SDK 位于 iPhoneOS16.5.sdk。

## 跨编译配置

1. 将工具链 usr/lib/clang/16.0.0/include 复制到 usr/lib/swift/clang/include，作为 Swift frontend 的 Clang 资源目录。
2. 从 Swift 5.10.1 官方仓库的 apinotes/Dispatch.apinotes 取得 API 名称映射，放入 SDK usr/include/dispatch/Dispatch.apinotes。链接为 https://raw.githubusercontent.com/swiftlang/swift/swift-5.10.1-RELEASE/apinotes/Dispatch.apinotes 。
3. Swift 编译使用目标 arm64-apple-ios16.4、显式 SDK、SDK 的 usr/lib/swift 搜索路径、工具链资源目录和 Objective-C 桥接头。
4. 同一编译中不要同时将另一份 Clang include 目录加入 -isystem，否则会重复定义 Clang 内置模块。
5. Objective-C 与 C 编译显式指定同一 Clang 资源目录。最终链接使用 SDK 的系统 Framework 与 Swift 库存根，不引入 Windows DLL。
6. 编译进程在 independent 目录中启动，以相对路径传入源码文件，并配置路径前缀映射，避免解压位置改变编译产物。

只运行 Swift 标准库测试不足以证明接收器能够构建。本机另行编译 Foundation、Network、AVFoundation 和 CryptoKit 的联合导入测试，再编译完整接收端。

## 本地构建

在 independent 目录运行以下命令。

~~~powershell
python tools/build_software_video.py
python build_carplay.py --identity-ipa "原始 IPA 的绝对路径"
python tools/build_software_video.py --host
python tools/test_software_video.py --ffmpeg "ffmpeg.exe 的绝对路径"
python tools/validate.py --ffmpeg "ffmpeg.exe 的绝对路径"
python tools/test_receiver_wiring.py
./tools/test_rust.ps1
python tools/package_source.py
python tools/verify_carplay_package.py
~~~

构建路径可通过 --sdk、--swift-frontend、--llvm-bin、--work 和 --output 改写。原始身份资源也可用 --identity-dir 提供。身份材料仅写到工作区外的临时 IPA 和最终输出 IPA，不写入源码归档。

完整编译日志位于 --work 指定目录的 compile.log。Swift 命令保存在同目录 swift-command.json，其中不含身份文件内容或 Wi-Fi 密码。

IPA 旁的 .build.json 记录版本、SHA-256、系统依赖、编译源文件哈希，以及真机验证状态。最终二进制为 ARM64 Mach-O，只有 iOS 系统依赖，没有 CarMode、8787 或浏览器服务依赖。

## 软件视频构建

vendor/software-video 包含 FFmpeg 7.1.3 与固定 x264 stable 归档的完整源码。SOURCES.json 记录原始下载位置及 SHA-256。软件库构建使用 Git Bash、GNU make 4.4.1 与同一 LLVM 和 SDK，在系统 TEMP/H6Link-software-video 中分别生成 ios 和 host 两套产物。源码目录不写入生成配置或对象文件。

本机 GNU make 来自 MSYS2 make-4.4.1-3-x86_64.pkg.tar.zst，下载地址为 https://repo.msys2.org/msys/x86_64/make-4.4.1-3-x86_64.pkg.tar.zst，归档 SHA-256 为 af0bdba17f06fe037f0194069adaa31a8fe45f1a11381501896aea1fae37bd5d。解包到 TEMP/H6Link-software-video/make，运行时使用 Git usr/bin 的 MSYS DLL。需完整解包 LLVM-MinGW 的 Windows 头文件与库，host 编译器用于 FFmpeg 构建辅助程序。

iOS 目标为 arm64-apple-ios16.4。x264 启用 ARM64 汇编、8 位 4比2比0，关闭 CLI 与 OpenCL。FFmpeg 关闭自动探测与其他组件，仅启用 H.264 解码和解析。生成配置检查 VideoToolbox 与 CoreImage 均为关闭。软件缩放在 SoftwareVideo.c 中完成，不依赖 GPU。

软件库 build.json 记录构建命令、生成配置和三个静态库哈希。完整应用构建通过 --software-prefix 选择 install 目录，并将这些配置纳入 IPA 旁的构建报告。匹配源码归档包含完整第三方库、构建脚本和源文件哈希涉及的文件。ios/CarPlayVideo.swift 与 VideoRecovery.h 保留供旧版参考，不参与当前视频转换路径。

## 验证边界

本机能执行协议测试、软件视频编解码与构建检查，不能代替用户 iPhone 与 H6 的联合运行验证。用户反馈 0.3.8 操作恢复正常，但画质不足。0.3.9 提高编码质量、替换缩放算法并保留输入色彩标记，需按 DEVICE-TEST-0.3.9.md 对比实车画质及前后台稳定性。源码接线检查不执行 Apple 框架，主机软件编解码和合成图样对比不能证明 iPhone 的后台调度或持续性能。

## 0.4.0 界面、设置与导出

正式 CarPlay 构建使用 ios/Main.m 的 UIKit 四页界面和 ios/Settings.m。视频帧率、CRF、VBV 在创建编码器前配置，默认继续为 20 fps、CRF18、VBV14 Mbps。音频混音器的 prebufferFrames 零值保持旧 80 ms 默认，正式应用通过设置提供 60/80/120/160 ms。

新增 ios/HeadUnitInfo.h 与工具测试，公开车机字段从既有 CarLife 握手读取，无额外扫描。LegacyMain.inc 与 LegacyCarLifeSink.inc 仅用于 build.py 的无 SDK USB 测试入口，正式构建不编译其中实现，归档保留对应源码。

可运行 python tools/test_features.py --ffmpeg "ffmpeg.exe 路径" 检查 90 种参数组合和默认输出与已交付 0.3.9 的一致性。该回归的基线源码归档路径为 dist/H6Link-0.3.9-independent-source.zip，源码分发排除 dist，复现此项时需另行提供之前交付的 0.3.9 源码归档。

本版未执行 UIKit 真机交互，日志导出的系统分享面板、车机实际字段及实际画质需安装后验证。
