# LocalViewer Reader — iOS 原生分支

独立 SwiftUI / UIKit 阅读与媒体应用，当前实现推进至全功能对齐蓝图的 **Milestone 3**，Android 阅读规则基线 **1.14.28.1**。工程、Scheme、Product 均为 `LocalViewerReader`，Bundle ID `moe.tarsin.localviewer.ios`，版本 `1.1.0 (4)`。M2 的既有 Codemagic 绿编基线保持；M3 的本地 254 项核心测试、官方软解二进制校验及云端／真机待验范围见 [M3 实施记录](docs/MILESTONE-3.md)。当前提交没有宣称完成 build 4 的 Xcode 实编或真机验收。

M3 接入真实 AVPlayer／AVPlayerLayer 与官方 MobileVLCKit 3.7.5 双引擎，视频 HUD、全手势、音轨／字幕／章节、系统画中画；独立音乐会话、歌曲／专辑／艺术家／收藏／播放列表、CUE 分轨、队列重排、随机循环、定时停止、封面、后台与锁屏控制、系统输出路由、与阅读器共用会话的迷你条。网络来源沿用原认证／Range／身份边界，重试共用 180 秒单截止状态机。两种引擎和所有入口均有真实接线；云端链接、实际样本和系统生命周期仍需按 M3 文档验收。

M1 新功能：图库／浏览／历史／设置四入口，平板侧栏、独立导航和浏览窗口恢复；69 个原编号调色板、Colorful Dark、AMOLED 与系统配色；长期 Files 文件夹授权和本地分类索引；网格／列表、目录独立排序、多选、收藏、分享／另存、回收站；分类历史和搜索记录；安全 EPUB 正文／图像双路径及 ComicInfo 系列；缩略图 HUD、排版、亮度／色温／灰度、常亮、幻灯片和当前页导出。完整实施与验收范围见 [M1 交付记录](docs/MILESTONE-1.md)。

本分支是与 Android 历史无父提交关系的 `ios-custom` 根分支。Android 工作树、其他分支和 ADB 设备不参与构建或运行。

## 工具链与构建

- iOS 16.0；iPhone / iPad；Swift 5 语言模式（`SWIFT_VERSION=5.0`），并发检查 `minimal`。
- 云端基线 Xcode 16.4；Swift Package tools 5.9；ReaderCore 零第三方依赖，App target 固定接入动态 AMSMB2 4.0.3 与经 SHA-256 校验的官方 MobileVLCKit 3.7.5 arm64 动态库。
- 固定 XcodeGen 2.44.1；官方包 SHA-256：`a2e905fb68446e9bb4008cdfe2e13e3f176d0cbcca828b71770f8e53fca91b73`。
- Windows：`python scripts/verify-ios.py`；Git Bash 分别执行 `bash -n scripts/install-xcodegen.sh` 和 `bash -n scripts/build-unsigned-ipa.sh`。
- macOS：`swift test`，然后 `bash scripts/build-unsigned-ipa.sh`。脚本也会先运行静态检查及核心测试。
- GitHub Actions 和 Codemagic 在 `main`／`ios-custom` push 时构建，GitHub 另支持手动 dispatch；两者调用同一打包脚本。
- 目标产物：`build/ios-artifacts/LocalViewerReader-1.1.0-4-ios-arm64-unsigned.ipa` 与 `SHA256SUMS.txt`。脚本检查 `iphoneos`、Mach-O `IOS` 平台、arm64、签名／描述文件边界、两个真实动态框架、许可证、图标与双语资源，并只在应用 target 将 Swift/C 编译警告视为构建失败。

Windows 结构检查不能替代 Swift 类型检查、macOS `swift test`、Xcode 编译和 iPhone 验收。本次不自动推送远端。未签名 IPA 需通过有效签名方式安装。

## 本地书库

从 Files 导入单个/多个 PDF、TXT、系统支持的图片、ZIP/CBZ，或完整图片文件夹；支持“使用 LocalViewer Reader 打开”。外部文件只读复制，安全作用域授权在复制和枚举完成后释放。导入依次使用 NSFileCoordinator、私有 Staging、格式验证、流式 SHA-256、封面、同卷移动和原子索引。

内部数据位于 Application Support 的 `Library/<UUID>`、`Trash/<UUID>`、`Staging`、`library.json`、`progress.json` 与 `operations.json`。操作日志先于移动/删除写入，启动恢复未完成操作；没有日志的未提交 staging 会被清理。正式书库不暴露给 Files；Documents/Imports 为可见交换区。回收站恢复保留 UUID 和进度；彻底删除仅操作已入回收站的内部副本。

图片和 PDF 使用统一 UICollectionView 阅读画布，按需渲染、独立封面与 96 MiB 页面缓存、串行重解码、单元格请求取消和文档代次校验。初显长边最多 4096px，缩放后最多 8192px，封面 512px。支持 LTR、RTL、纵向分页、Webtoon、纵向连续和横条；横屏双页、封面独页、双页间距可设置。保留其余布局枚举编号供未来扩展。

TXT 支持自动/手动 UTF-8、UTF-16LE/BE、GB18030、GBK、Big5；BOM 优先，64 KiB 样本检查允许仅在样本边缘回退最多 3 字节。CoreText 分页使用 UTF-16 位置；章节识别包含中文/繁体/罗马数字/Markdown/卷/特殊标题与印刷目录折叠。目录可搜索；无章节时提供页码；书名首行指向第 0 页。旋转或修改字号重新分页并恢复锚点，进度写入防抖 1 秒，退出或失活立即刷新。

## 定制手势

1. 图片和 TXT 长按进入准备态，松手开始连翻；普通 PDF 可按住即播。长按成立后记录手指原点；方向只锁一次。上下调速，左滑选择滚动、右滑选择翻页；PDF 不提供左右切换模式。
2. 长按放大默认关闭。开启倍率 `1.2 / 1.4 / 1.6 / 1.8 / 2.0×`，初次恢复 `1.6×`；200ms 激活，普通松手复原，可选再次长按切换，拖动 2×；第二指加入保留当前比例交给捏合。TXT 始终用长按连翻。
3. `image_auto_turn_mode` 与 `ebook_auto_turn_mode` 分开保存，`reader_auto_turn_position` 共享。仅有效水平模式选择保存记忆；非法值由当前布局回退。默认速率 2 页/秒，滑轨顶部 12 页/秒，底部 60 秒/页；采用 Kotlin 半值舍入规则。
4. 阅读器由独立 `fullScreenCover` 打开，提供明确返回按钮。左缘中段 `24×min(200,H)pt`，右移超过 10pt 且大于纵移 1.5 倍时打开目录。其他边缘区域留给页面/系统。120pt（iPad 104pt）为约 2cm 的初始校准值。
5. 默认单击不等待双击，连点逐次响应且禁止自动跨文件。仅连翻活跃时跟踪双击停止（300ms、40pt）。可选双击缩放具有独立延迟路径；播放态双击停止优先。速度浮条 3 秒收起、触摸暂停计时、1× 复位；多指、目录/菜单、首尾、失活和退出均统一停止，恢复此前屏幕常亮状态。

## 解析安全与隐私

ZIP 支持 Stored / raw Deflate / data descriptor，随机访问中央目录与本地头，不整体展开。拒绝加密、多卷、ZIP64、绝对路径、上级路径、反斜杠/盘符、符号链接、重名覆盖、重叠记录、区间越界与 CRC 错误。中央目录≤32 MiB，条目≤50,000，单页和单条压缩输入≤128 MiB，声明总大小≤8 GiB，膨胀比≤1000。Compression 分块处理并要求 END、精确输出长度与 CRC，防止无进展循环。

ComicInfo.xml 限制 1…524,288 字节、深度≤32，拒绝 DTD/实体声明和外部实体。只读取根节点直接子字段 Series/Number/Title/Writer，每字段≤512 UTF-16 单元。错误元信息不阻止普通图书读取。

首帧后约 2 秒自动运行轻量离线自检，与手动操作共享任务。设置中的“运行自检并复制报告”仅由用户操作复制。报告由枚举与固定字段类型构造，Markdown 内嵌同一份 JSON；只输出应用/规则版本、渠道、设备类别、系统主次版本、是否实体设备与固定探针状态。没有任意错误文本、书名、文件名、路径、内容、地址、凭据、Token、设备标识或堆栈字段。真实手势和 SMB 互操作保持 `untested`，不以模拟探针推断通过。

## 复核与验收

文件职责见 `docs/FILE-MANIFEST.md`，验证与重点风险见 `docs/VALIDATION.md`。SwiftPM 测试覆盖速度曲线、方向锁、点击/双击、播放积分、双页、编码、目录、XML、ZIP 与白名单。首次云构建应先确认 `swift test`，再审查 Xcode SDK/Swift 类型结果。真机需覆盖 D01–D20：导入、极速连点、长按方向锁、浮条、捏合/长按缩放、横屏/RTL/独页封面、目录边缘手势、字符锚点、锁屏/来电、回收站和长时间高速播放。

M2 的 WebDAV/AList/OpenList、SMB2/3、OPDS 1.2/2、Plex、Emby/Jellyfin、Navidrome/Subsonic，来源编辑／测试、Keychain、批准的备用地址和统一传输中心保持。M3 将音视频入口从 Quick Look 接入真实内置播放器，并保留本地阅读器；具体平台边界见 MILESTONE-3.md。M4 加密备份与高级格式尚未纳入。许可证 GPL-3.0；MIT 与 VLC LGPL 声明见 NOTICE 和随包许可证。
