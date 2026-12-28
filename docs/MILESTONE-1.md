# Milestone 1 — 1.1.0 (2)

日期：2026-12-29。实施仓库 `E:/GPT/LocalViewer-ios-custom`，分支 `ios-custom`，基线 `a9a257de204b6c5ce95093e842ee4147424d7b36`。设计依据为 `E:/GPT/LocalViewer-ios-full-parity-spec-63a.md` 的整体架构、UI、M1、构建及验收章节。

本次只提交本地代码；未 push、未触发云构建、未安装 IPA、未操作 ADB。Android 仓仅只读核对颜色定义，不改源码、历史或配置。以下“已实现”指真实代码和入口已接线；Windows 无 Apple SDK，UI、权限与实际解析效果仍需云端及设备验收。

## 功能和主要文件

| 范围 | 实现 |
|---|---|
| 导航 | `App/Shell/AppShell.swift`、`AppRouter.swift`：图库 Library → 浏览 Browse → 历史 History → 设置 Settings；手机 TabView 和可重复点击的导航按钮；平板 NavigationSplitView 与 80pt 侧栏；四个独立 NavigationStack；目录窗口复制／关闭／切换、导航路径和滚动锚点持久化。阅读器全屏，退出回原栈。浏览重复点击或左滑打开按屏幕比例布局的面板。 |
| 图库 | `LibraryHome.swift`、`MediaGrid.swift`：照片／视频／图书、音乐分类和目录聚合；最近最多 50 项、收藏与继续阅读折叠区；懒加载封面、列表／网格、50–200pt 单元、四档比例、四种副标题、收藏／类型／页码角标。 |
| 主题 | `Core/PaletteCatalog.swift`、`ThemeRules.swift`、`App/Theme/ThemeStore.swift`：69 组 Android 原编号、按亮度排序的五阶色板，默认浅色 #22／深色 #21；Colorful Dark 色阶移位；Solarized 配对、原文字色；近黑／白对比选择、Oklab 色阶插值、默认背景与 AMOLED 优先级；0 使用 iOS 系统颜色，-1 深色跟随浅色。实时保存、全局 SwiftUI 及 UIKit/CoreText 阅读器同步。 |
| 资源与索引 | `MediaModels.swift`、`CatalogSnapshot.swift`、`MediaIndex.swift`：来源命名空间 + 稳定对象 ID + 归档成员；图片、画廊、漫画归档、PDF、TXT、EPUB、电子书、音频、视频、播放列表、光盘和普通文件分类；显式能力集合；旧 Book UUID 保持；真实本地文件元数据与只读目录扫描。 |
| 文件授权 | `FilesAccess.swift`、`DocumentPicker.swift`：Files 文件夹原位授权与 bookmark 保存；解析、陈旧续期、撤销／离线／需重新授权状态；严格持有和释放 security scope，扫描不随符号链接走出目录。失败保留旧授权及缓存索引，用户可重新授权或仅移除来源登记。 |
| 浏览 | `BrowseHome.swift`、`MediaGrid.swift`：来源和子目录、局部搜索、搜索建议／记录；名称自然序／修改日期／大小，字段分别记忆方向；按来源和目录独立显示覆盖。原位目录默认只读，导入副本继续走 Staging、SHA-256、原子索引及日志。 |
| 多选 | `BrowserRules.swift`、`FileActions.swift`：长按、全选／反选、选中数量；每种动作显示可执行／跳过数；收藏、分享、Files 另存、回收站、恢复、永久删除。确认后从当前模型重新求有效集合。导出先协调复制成独立临时快照，分享结束释放；不扩大目录授权。 |
| 回收站 | `LibraryStore.swift`、`LibraryJournal.swift`：沿用逐项持久化事务和操作日志；保留 UUID、原书与进度；只有内部已回收副本允许永久删除，直接后端入口也不能修改外部目录。保持重复 UUID 校验和未完成日志恢复。 |
| 历史 | `HistoryView.swift`、`BrowserRules.swift`、`MediaIndex.swift`：504 默认掩码、分类与默认分类、来源优先级、独立目录区；历史按打开时间排序；搜索时临时搜索所有已记录类型，不覆盖分类；总／分类／目录／关键词记录开关、单项删除和清空。关闭历史后，包括旧书库 lastRead 在内的写入也遵守策略；阅读进度仍独立保存。 |
| EPUB | `SafeXML.swift`、`EPUBParser.swift`、`EbookMarkup.swift`、`EPUBPageSource.swift`：container → OPF metadata/manifest/spine → EPUB 2 NCX／EPUB 3 NAV；段落、标题、强调、内嵌图片、SVG image 引用；正文混排以保序的独立图片页呈现，图像路径按 spine 排序。TOC 锚点、章节稳定 ID、UTF-16 偏移、页码恢复；正文／图像模式分别保存进度。 |
| EPUB 安全 | XML ≤4 MiB、深度 ≤64、节点 ≤50,000，正文总输入 ≤32 MiB、spine ≤4,096；拒绝 DTD／实体、远程资源、绝对路径、重复编码与容器外逃逸；必须对应 manifest 和 ZIP 中真实成员；复用 ZIP CRC／尺寸／压缩比校验；加密包明确报错，不加载 WebKit、脚本或网络。 |
| 系列 | `ComicSeries.swift`、`LibraryHome.swift`、`FilesAccess.swift`：CBZ／ZIP 和含 ComicInfo 的图片目录，Series／Number／Title／Writer；章节自然序、作者、最近章节续读、章节面板、前后章。Files 同目录冲突系列回退普通浏览；独立导入副本在逻辑书架按系列分组。元信息损坏不妨碍普通阅读。外部内容大小／日期变化失效封面。 |
| 归档 | `TARReader.swift`、`ArchiveBrowser.swift`：ZIP／TAR 虚拟目录逐层浏览，按成员读取；TAR 校验和、路径、大小、成员数和类型限制，不接受链接／PAX／GNU 扩展；CBT 漫画阅读。成员读取及临时文件能力为只读。 |
| PDF | 沿用 PDFKit 目录和渲染；新增加密 PDF 导入和阅读时临时密码解锁，密码只留当前会话，退出清除，永不写配置或诊断。PDF 缩略图／跳页使用同一 HUD。 |
| HUD | `ReaderHUD.swift`、`ReaderMetadata.swift`、`ReaderScreen.swift`：页码／百分比／章节、滑块和缩略图；图片页序 Name／Date／Size 及方向独立保存；原图／ZIP DOS 日期／TAR 修改时间均参与实际排序；亮度、恢复系统亮度、色温、灰度、对比度、背景、常亮；时钟、文件名和 EXIF／像素／颜色／镜头信息；当前页复制／分享／PNG／JPEG 另存；顺序／随机／循环幻灯片。 |
| 正文排版 | CoreText 字体系列、字号、行高、段间距、首行缩进、页边距、对齐方式；旋转／样式改变按文字锚点重新分页。默认参数保留 Stage 1 行为。 |
| 原阅读规则 | 保留双击／长按缩放、image/ebook 独立连翻模式、共享速度、24pt 左缘目录、立即点击、PDF 策略、双页／RTL、失败重试、后台／多指统一停止。原 AutoTurnMachine、ReaderRules、手势实现及其回归断言继续使用。 |
| 设置／诊断 | `LocalSettings.swift`：通用、源、隐私、下载、高级、关于；真实主题／浏览／阅读／历史／存储管理入口；清理封面、回收站、诊断复制与版本。ProbeLatch 移至 Core，NSLock 保护并在锁外恢复 continuation，声明 @unchecked Sendable，实际使用类可被 XCTest 竞争测试覆盖。 |
| 资源／构建 | 中英经典 .strings，0 重复键，所有新增静态／动态键及占位符一致，5 条精确连翻文案保留。project.yml／诊断／关于／IPA 校验统一 1.1.0 (2)。iOS 16、Swift 5.0、minimal 不变；根 Package 和应用均无第三方依赖，构建将警告视为失败。 |

## 数据兼容与明确边界

M1 使用独立、版本化、验证后原子写入的 `media-index-v1.json`，由 actor 串行访问；保留 `library.json`／`progress.json`／`operations.json` 的原路径及恢复协议。蓝图中的 SQLite 是后续高频索引的存储建议，本批没有替换已经通过验证的原子书库事务。新增 Book／ReadingProgress 字段均为可缺省的 Optional，旧数据正常解码，历史迁移使用一次性标记，清空历史后不重新导入 lastRead。

本批不接入 AMSMB2、VLCKit、网络来源或伪造远程列表；完整音视频播放、队列、后台和 PiP 属于 M3，当前使用系统 Quick Look 预览其支持的本地媒体。TAR 仅支持普通文件／目录与标准八进制头；RAR／7z／MOBI／AZW、DRM、不受 ImageIO 支持的格式继续明确不支持。Markdown 为轻量正文／标题读取；HTML／FB2 使用受限 XML 正文解析，不承诺浏览器 CSS 或完整 HTML 容错布局。EPUB 的内嵌图像保序分页，不使用网页引擎。

## 自动化与实际验证

原 32 个 XCTest 方法不删除、不改写。新增 72 个方法，共 **104**：

| 组 | 覆盖 |
|---|---|
| BrowseRulesTests | 自然排序、日期／大小、独立方向、收藏置顶、7 模式、来源目录偏好、分类。 |
| HistoryRulesTests | 504 掩码、来源优先、隐藏／回收、写入策略、关键词匹配、搜索隐私／去重／上限。 |
| SelectionRulesTests | 只读及伪造写能力拒绝、混合多选、恢复／删除状态、能力撤销。 |
| ThemeRulesTests | 全 69 编号和亮度序、默认十色、Colorful Dark、AMOLED、系统／跟随、Solarized、非彩色角色、背景覆盖、对比和插值。 |
| ComicSeriesTests | 自然章节、目录冲突、独立导入系列、无元数据、最近章节、来源隔离。 |
| MigrationTests | Stage 1 JSON／UUID／回收站／偏移、重复 UUID、bookmark 状态、目录索引往返和越权拒绝、极端进度归一化、关闭旧历史写入。 |
| EPUBTests | 正文／图片／混排／直接图片 spine、NAV／NCX／锚点／TOC 回退、缺失／重复／加密、路径／远端／未登记图片、脚本不执行、XML 实体／UTF16／深度／大小、取消和真实 ZIP+CRC 接线。 |
| TARTests | 成员／修改时间、危险路径／链接／扩展拒绝、校验和／截断、重名。 |
| SlideshowTests | 顺序／随机唯一遍历、循环、取消、空／单页。 |
| DiagnosticsConcurrencyTests | 50 轮 ×16 并发完成／超时竞争、重复 finish 只返回首结果。 |

Windows 实测输出见 `m1-windows-verification.txt`：普通 Python、`python -S`、每份 Bash `-n`、`git diff --check`。另外使用忽略目录 build 下的开发期语法解析器检查全部 Swift 文件；该工具不进入应用／SwiftPM／云构建，不构成运行库依赖，也不能替代 Swift 类型检查。

本机没有 Swift／Xcode。**本次没有执行上述 104 个 XCTest、没有 Xcode 编译记录、没有证明 0 warnings，也没有真机通过记录。** 云构建必须先执行全部 XCTest，再完成 Xcode 16.4 Release iphoneos arm64 编译；Werror 门禁使新警告阻止打包。

## 云端及设备验收重点

1. 确认 `swift test` 104 项及原 Apple libcompression 尾字节兼容断言。检查 XMLParser namespace 行为、NAV 属性、ZIP/TAR fixtures、Oklab 色阶、NSLock continuation 竞争与旧日志故障恢复。
2. 检查 Swift 5 actor／Sendable、UIViewControllerRepresentable、UIDocumentPicker、bookmark API、PDFKit 解锁、CoreText 字体／页面锚点和 ImageIO 属性签名。确认 ProbeLatch 原两条警告消失，所有警告门禁通过。
3. 检查四个 NavigationStack／TabView／NavigationSplitView、嵌套路径恢复、手机返回栏及重复点击、平板侧栏／面板尺寸，完整中英菜单与 69 色板实时切换。
4. 真实 Files／iCloud／外接盘：授权、重启、陈旧续期、撤销、离线、重授权、扫描过程中变动；确认 scope 平衡，恢复原目录／搜索／滚动位置，原位目录无修改能力。
5. 实际 EPUB 2／3、正文／图像／混排、目录锚点、模式切换、旋转和进度恢复；多卷 ComicInfo 图片目录与 CBZ 冲突／损坏回退；PDF 临时密码与轮廓。
6. 多选混合内部／外部来源，检查可执行／跳过数、系统分享／另存、取消、回收／恢复／永久删除及日志中断恢复。确认关闭历史不继续写历史及 lastRead，清空后不迁移复活。
7. 真实阅读保留 Stage 1 D01–D20，补 HUD、缩略图、颜色／排版、长时间幻灯片、后台／锁屏／来电停止及亮度／常亮还原；以设备证据分别记录，不把结构通过当作业务通过。
