> Current source: **1.1.4 (11), remote galleries and Files sibling-image navigation**. See [REMOTE-GALLERY-BUILD11.md](REMOTE-GALLERY-BUILD11.md) for current Windows/WSL evidence and pending Codemagic / iPhone acceptance. The records below and other build documents retain their original historical results.

# 实施验证与首次编译关注点

> 以下为 Stage 1 历史验证记录。当前 1.1.0 (2) M1 的功能、104 项 XCTest 登记、370 组双语资源及本轮 Windows 实测请以 `MILESTONE-1.md`、`m1-windows-verification.txt` 为准；本轮未执行 Swift／Xcode／真机验收。

日期：2026-12-29。工作树 `E:/GPT/LocalViewer-ios-custom`，分支 `ios-custom`。设计契约为 `E:/GPT/LocalViewer-ios-design-spec-63a.md` 全部 16 节；本次完整通读并处理 `E:/GPT/LocalViewer-ios-second-audit-63a.md` 全部 P0/P1、P2 与 CI/资源章节。

基线为独立 orphan 根提交 `f8e1e1b5a3e8f4d72401599008fc9d8e2e44ce68`。本次新增本地修复提交，保留该唯一根，不合入 Android 历史、不推送远端。提交 SHA 在交付回复中给出，避免文档引用自身提交。

## 验证边界与 Windows 实测

已执行 `python scripts/verify-ios.py`、`python -S scripts/verify-ios.py`，以及所有 `scripts/*.sh` 的 Git for Windows Bash `-n`。完整最新输出见 `windows-verification.txt`。

本机没有 Swift / Xcode。**32 个 XCTest 方法已登记，但未执行 swift test；未执行 Xcode 编译、模拟器、iPhone/iPad 真机验收，未产出或安装 IPA。** Python 的独立算法复算和源代码门禁不等于 Swift 测试或 Apple SDK 行为通过。本次没有 ADB 操作。

预检采用标准库受限 YAML 解析器；安装了 PyYAML 时另做独立解析，`python -S` 验证纯标准库路径。资源为 108 组双语键、1024×1024 RGB 无 Alpha 图标及隐私清单。40 个 Swift 文件均经过词法括号、框架边界和 iOS 16 API 门禁；这些检查不证明 Swift 类型/隔离语义正确。

## 二审 P0 / P1 修复对照

| 编号 | 主要文件 | 最终处理 |
|---|---|---|
| P0-01 | Core/TextDecoder.swift、DocumentTests.swift | 主/次零字节计数改为严格主导且至少 2 倍；合法 UTF-8 中稀疏 NUL 需更强证据才转 UTF-16。保留原失败断言，增加 LE/BE、ASCII 与稀疏 NUL 回归。无 BOM 识别仍为启发式，歧义文本可手选编码。 |
| P0-02 | ReaderGestures.swift、verify-ios.py | 显式导入 UIKit.UIGestureRecognizerSubclass；门禁扫描所有自定义识别器文件。当前两个子类均在已导入文件中。 |
| P1-01 | ReaderSession.swift、ReaderScreen.swift | loadGeneration 与画布 generation 分离；加载时禁用布局菜单并保护布局入口。加载成功独立触发画布代次。 |
| P1-02 | ReaderSession.swift、ReaderScreen.swift | 请求/成功编码分离；成功才提交，失败回退。旋转沿用进行中的请求；保存使用成功编码/页数/进度快照，错误页有自动识别重试。 |
| P1-03 | ReaderGestures.swift | selector 长按计时器加入 RunLoop.main 的 common 模式，校验 timer 身份、当前交互与 possible 状态。 |
| P1-04 | ReaderGestures.swift、ReaderCanvas.swift | possible 取消为 failed，began/changed 取消为 cancelled；主触点及交互结束标记避免重复取消，竞争 reset 通知外层；根视图开启多指，第二指交接保留捏合比例。 |
| P1-05 | ReaderCanvas.swift、ReaderGestures.swift | 实际触点命中 cell；弱引用加每次绑定 UUID 固定缩放目标，长按/拖动/复原/开关沿用同一目标，复用后不操作另一页。 |
| P1-06 | ReaderGestures.swift、ReaderCanvas.swift | 自定义目录识别器持续跟踪，恰好 10pt 保持 possible；内外 pan 均等待目录失败。复用公共边缘/高度/slop 常量，排除重试控件及其子视图。 |
| P1-07 | ReaderSession.swift、ReaderCanvas.swift、AutoTurnDriver.swift | TXT 横条/分页按行均切纵向连续；成功完成锚点 jump 后才设 canvasReady，帧驱动同时等待文档与画布，保留未就绪期间的状态。 |
| P1-08 | ReaderCanvas.swift、ReaderSession.swift | 分页恢复坐标和进度统一使用零小数偏移；切布局立即清除快照连续偏移，恢复期间抑制滚动回写。 |
| P1-09 | TextNavigation.swift、TextPaginator.swift | 零可见长度按完整 composed sequence 获取回退边界，正常可见区也不切断尾部组合字符。CoreText 无法放下首字符时明确报错，不制造空页。 |
| P1-10 | ChapterParser.swift、TextNavigation.swift、TextPaginator.swift、TextPageSource.swift | 换页符一次前向扫描、分页单调游标；章节/页码映射和滚动中的章节定位用二分；NSString 范围流式解析，保留长 Markdown/空格语义；只存 range/anchors、共享一个 framesetter；解析/分页/渲染检查取消，队列传递取消信号。 |
| P1-11 | ZIPReader.swift、ArchiveTests.swift | withUnsafeBytes 设置输入后 defer 复位指针/长度；中间块输入耗尽立即补块，最终块单独 drain；保留 END、无进展、精确大小、CRC/尾部检查，补边界/空流/截断/多余尾字节回归。 |
| P1-12 | LibraryModels.swift、LibraryJournal.swift、LibraryStore.swift | 解码索引/日志后先查 UUID 唯一、文件名、非负页数，再写盘/移动；进度页码/偏移/小数归一化，避免书架 +1 溢出。重复 UUID 抛可捕获错误。 |
| P1-13 | LibraryJournal.swift、LibraryStore.swift | actor 与测试共用 Foundation 日志路径。先恢复再派生进度快照，恢复失败保留日志并阻止写进度；两个索引持久化后才删日志，删除后的书不被旧进度复活。 |
| P1-14 | ReaderSession.swift、ReaderCanvas.swift、双语资源 | 渲染返回 Result，低清/高清失败均有错误占位/重试；可见失败停止连翻，当前失败页禁止新播放。代次和绑定身份阻止旧异步回调覆盖重试。 |

附加修复：加载/渲染 Operation 在主线程交付完成前保持有效，避免队列释放已完成操作后，弱引用检查丢弃有效回调。

## P2 与工程/云构建复核

- P2-01/02：无 Apple Compression 的主机明确跳过 Deflate 成功回归，Stored 保留；旧中文编码缺失由独立能力测试标记跳过，Darwin 缺失仍失败。
- P2-03/04：DisplayLink 无 owner 自行 invalidate；画布 detach 主动 stop 并恢复此前常亮状态。
- P2-05/06：目录区域复用 ReaderRules；页码相同不重复发布 Published page。
- P2-07：导入未提交且无待恢复日志时清理 staging/封面；有日志则保留恢复所需内容。
- P2-08：校验有/无签名 descriptor 的长度、CRC、压缩/原始大小；不得跨下一 local record / central directory，补字段损坏/截断测试。
- P2-09/10：GitHub 缺少 Xcode 16.4 立即失败，共享脚本验证实际版本等于 16.4；Codemagic 显式声明 ios-custom push 与取消旧构建。未推送，未触发构建。
- P2-11：增加下列针对门禁与独立样本模型，保留纯标准库路径。

project.yml 仍仅把 App/Core/Resources 编入应用；Tests 由 SwiftPM 编译。新 Core 文件由现有目录规则纳入两目标。Info、VariantGroup、图标、隐私资源归属不变。XcodeGen 2.44.1 摘要 a2e905fb68446e9bb4008cdfe2e13e3f176d0cbcca828b71770f8e53fca91b73、可执行路径及未签名 arm64/iphoneos/Mach-O/资源/SHA256SUMS 门禁保留。本次未重新下载官方 ZIP；二审已有实际下载证明，本次仅做本地静态复核。

## 新增 XCTest：14 方法，合计 32 方法

| 文件 | 新增覆盖 |
|---|---|
| DocumentTests.swift（5） | 无 BOM LE/BE；稀疏 NUL UTF-8；旧编码主机能力；Emoji/组合字符/ZWJ 与二分/换页符；取消、大正文行、长 Markdown 标题及超长前导空格。原无 BOM LE 失败断言保留。 |
| ArchiveTests.swift（3） | 0/65535/65536/131072/196613 字节原始 DEFLATE Stored block、多块/descriptor/截断/多余尾字节；descriptor 有/无签名/字段损坏/相邻边界；独立 zlib 样本最终恰满 65536 字节输出。 |
| LibraryIndexTests.swift（6） | 重复 UUID/危险文件名；极端进度/+1 安全；已移动事务恢复/进度顺序/幂等；library/progress 写盘失败故障注入与日志保留；无效日志在移动前拒绝；旧进度不能复活已删除书。 |

原 ReaderRules、Gesture、Privacy 等回归保留。文件系统测试只用 UUID 临时目录，与用户书库隔离。所有 Swift 测试等待 macOS 真实执行。

## 新增 Python 门禁

- 全仓自定义识别器子模块；selector/common timer、取消/reset、多指、内外 pan、持续目录阈值、实际触点与复用身份。
- 文档/布局代次、ready 入口、成功编码快照、自动重试、TXT 纵向、恢复信号、分页偏移清零。
- 组合字符/排版失败、单次换页扫描/二分、流式章节、共享 framesetter、取消。
- Compression 指针 defer/分块/END/无进展、descriptor 边界；UUID/极端进度、日志验证与索引写入顺序、保存前恢复。
- 渲染 Result、错误占位/重试/本地化、失败停止；严格 Xcode 16.4、Codemagic 分支触发。
- 独立复算无 BOM LE/BE、稀疏 NUL/控制字节、二分边界/重复偏移、原始 DEFLATE 多块与最终满输出样本。Python 模型不能代替 Apple Compression/CoreText 执行。

## macOS Xcode 16.4 待确认

1. swift test 全部 32 方法，重点看 Foundation 中文编码、composed sequence、Deflate END/最终 drain、文件系统故障注入。
2. XcodeGen、Swift 5 类型检查/minimal 并发；UIKit 子模块、私有识别器 ObjC selector、主线程回调、CoreText 桥接/共享 framesetter 的真实编译与绘制。
3. en/zh-Hans VariantGroup、108 键、Assets/隐私资源，严格 Xcode 选择与双云触发实际日志。
4. iphoneos/IOS/arm64、1.0.0 (1) 未签名 IPA 的 Payload/资源/无签名文件/SHA256SUMS；任何测试或编译失败停止打包。

## iPhone / iPad 真机待验收

按设计 D01–D20，重点覆盖加载菜单/旋转、错误编码退出/锁屏后重开、长按 tracking common mode、多指/捏合交接、系统取消/竞争 reset、第二张连续可见页缩放及复用、缩放后左缘目录/恰好 10pt 后继续移动、TXT 横条转按行的首帧等待、连续到分页再重启的整页对齐。

分别记录 Emoji/ZWJ/组合字符跨页、无法排版的明确错误、大 TXT 解析/分页/取消/内存峰值、书库写盘中断后的重试、后续图片 CRC/解码或 PDF 渲染失败的占位/重试/自动停止。12 页/秒、横屏双页/RTL/封面、PDF CropBox/旋转、锁屏/来电/后台停止与常亮恢复仍需真实设备。

诊断白名单与离线策略不变，真实手势探针继续 untested。静态预检、Swift 核心测试、云编译与真机验收分别记录。
