# LocalViewer iOS 1.1.1 (7) UI 统一交付

日期：2026-12-29。分支 `ios-custom`，实现基线 `24e6cea68b8d340b6d0361f977c7da11b52ed225`。完整读取 `E:/GPT/LocalViewer-ios-ui-unify-spec-63a.md` 的 18 节后，按主题外壳、图库、浏览/历史/设置、二级表面、版本验证五阶段实施。只修改 iOS 项目，不 push，不操作 Android 仓或 ADB。

## 主题与组件

- `Core/ThemeSurfaceRules.swift` 的 `LVThemePalette` 是 UI 色阶的纯 Swift 解析器。复用现有 `ThemeRules.selection/colors`、`RGB.mixed` Oklab 和 `RGB.contrastingText`，不改原 69 色板数据、配置默认值、配置编码或原阅读器算法。
- `App/Theme/LVDesignSystem.swift` 提供完整 `LVThemeTokens`、`ThemeTokens` 兼容别名和 `colors: ThemeColors` 契约；提供 `LVLayout`、`LVTypography`、`LVScreen`、`LVNavigationBar`、`LVNavigationRail`、`LVCapsuleSearchBar`、`LVTopPillBar`、`LVTopAppBar`、`LVPrimaryPillButton`、`LVEmptyState`、`LVSectionCard`、`LVSettingsGroupCard`、`LVMediaCard`、`LVFilterRow`、`LVSelectionBar`、`LVSheetSurface`、`LVActionSheet` 和共享添加来源入口。
- `LVForm` / `LVList` 保留原生安全输入、Picker、Toggle、队列移动/删除和无障碍语义，同时显式隐藏系统滚动底色，设置主题行背景、分隔线、最小 56 pt 行高和二级导航背景。设置主入口使用自绘 16 pt 圆角分组卡片。
- 主页面隐藏系统导航栏，实体背景铺至状态栏；底栏容器背景延伸至 Home Indicator。主外壳不再使用系统 `TabView` 或 `NavigationSplitView`，四条 `NavigationStack(path:)` 在同一个 ZStack 中始终保活，只切换 opacity/交互/无障碍可见性。600 pt 断点仅切换导航控件。
- 保留 `router.select` 的全部重选行为与长按图库分组行为，短按和长按互斥；切换页签收起键盘。迷你条和底栏放入同一个 `safeAreaInset(edge: .bottom, spacing: 0)`，从内容向下依次为多选操作条、迷你条、底栏、安全区。

## 四项截图痛点的实现规格

| 项目 | build 7 尺寸 | Android 截图基准 `#0` 浅色 | 原 iPhone `#21` 彩色深色对应实现 |
|---|---|---|---|
| 顶部/页面背景连续 | 只有实体背景忽略安全区，控件遵守安全区 | `#F9F8FE` | `#2D4A53` |
| 搜索胶囊 | 高 56 pt、半径 28 pt、手机左右 24 pt、安全区下 8 pt、内部左右 4 pt、图标点击区 48 pt | `#EEEDF3`，文字 `#47464F` | `#42636E`，文字 `#FFFFFF` |
| 空库添加按钮 | 视觉高 40 pt、点击高至少 48 pt、左右 padding 24 pt、加号 24 pt、字间距 8 pt、字号 14 pt；中文约 150 pt 宽；剩余内容区居中 | `#4D5C93` / 白字 | `#F7FBFF` / `#0A0A0A` |
| 底栏背景 | 高 80 pt + 安全区；四项等分；无材质、阴影或默认分隔线 | `#EEEDF3` | `#42636E` |
| 底栏选中项 | 仅图标背后 56 × 32 pt、半径 16 pt、顶部 12 pt；标签在胶囊外，间隔 4 pt、字号 12 pt | `#DFE1FA`，图标 `#4D5C93` | `#98BFCE`，图标回退 `#0A0A0A` |
| iPad 导航轨 | 窗口 ≥600 pt 使用 80 pt 左轨；四项整体居中；≥840 pt 项间距 12 pt，其余 4 pt | 继续使用 surfaceContainer | 同左 |

搜索宽度保留 Android 双层边距与 720 pt 外层上限：手机两层各 12 pt，常规 iPad 两层各 20 pt，最大可见宽 680 pt。搜索历史在聚焦、无查询且历史总开关/搜索记录开关/实时授权均允许时，在同一个圆角表面最多展开两行；提交才写搜索记录。目录的远程搜索仍只在提交时请求网络。

`#0` 浅色改为确定性的跨平台 M3 截图基准，这是本批明确的显示策略决策，不是 iOS 壁纸动态取色。设置名称同步说明“跨平台 M3 配色（截图基准）”。没有把用户的 `#21/#22` 自动改成 `#0`；要复现 Android 浅紫截图，可在外观中选择浅色及 `#0`。普通 `#0` 深色保持 Android 的 `#2A2A2A/#303030` 灰阶。

| 常见主题 | background | surfaceContainerLow | surfaceContainer | surfaceContainerHigh | secondaryContainer | primary |
|---|---|---|---|---|---|---|
| 浅色 #22 | `#CAD2C5` | `#C3CCC0` | `#BBC7BA` | `#ABBBAF` | `#7A9F86` | `#354F52` |
| 普通深色 #21 | `#1B232A` | `#1D272F` | `#202C34` | `#23333B` | `#42636E` | `#D0E4EE` |
| 彩色深色 #21 | `#2D4A53` | `#375660` | `#42636E` | `#517480` | `#98BFCE` | `#F7FBFF` |
| AMOLED #21 | `#000000` | `#1D272F` | `#202C34` | `#23333B` | `#42636E` | `#D0E4EE` |

Solarized #1 深色映射 #2，保留 `#586E75/#93A1A1` 前景例外。彩色深色优先于 AMOLED/默认背景覆盖；用户显式开启彩色深色才同步切换深色模式，启动/恢复不改主题模式。选中图标与指示器低于 3:1 时使用 `onSecondaryContainer`。全部 69 色板两种外观与彩色开关组合都有对比度单测。

## 页面覆盖

| 页面/入口 | 本批覆盖 |
|---|---|
| `LibraryHome` | 观察独立 NetworkWorkspace；按未分类/未搜索候选全集判断空库；仅空库无源时显示居中添加按钮；存在来源或其他媒体时保留分类；音乐/视频重选与分类双向同步 |
| `MediaCollection` | 单一自绘搜索栏、权限约束的搜索建议、筛选头、排序/显示菜单、条件最近/收藏/续读、100 pt 默认自适应网格、手机 56 pt/平板 80 pt 列表封面、主题多选条；沿用 ResourceID、原 FolderPreferences 键、滚动锚点、导出和权限确认 |
| 添加来源 | 主题底部菜单提供文件、长期 Files 授权、网络来源；菜单关闭的 onDismiss 才启动下一个呈现；原导入文件夹仍在显示菜单/浏览入口 |
| `BrowseHome` / `FolderBrowser` / `ExplorerPanel` | 胶囊工具栏、存储/网络/文件夹来源网格卡片、授权状态、目录主题背景、现有窗口/复制/激活/关闭及 12 窗口限制；当前窗口主题高亮 |
| `HistoryHome` | 同款搜索、独立筛选 chip、跨分类搜索、无目录历史不显示分组；独立 120 pt 历史空状态；清空确认和重选回顶保持 |
| **`LocalSettingsRoot`** | **真实设置首页**，64 pt 顶栏、三组 16 pt 圆角卡片与主题图标；九条原设置路由保持 |
| `LocalSettingsPage` / `SettingsView` / `PlaybackSettings` / `ThemePicker` | 主题分组输入/设置；阅读器设置与设置首页均覆盖；五色色点、实时浅深色预览、可点击色板行；两个落后版本显示均使用 `LVAppVersion.display` 读取 Bundle 两个实际版本键 |
| **`AppRoute.trash → MediaCollection(..., trash: true)`** | **真实回收站主入口**，独立空状态、主题搜索/卡片、批量恢复及永久删除确认；旧 `TrashView` 同步主题化与独立空态 |
| 音乐库/分组详情/播放器/队列 | 胶囊搜索、筛选、排序、同一播放会话、主题播放器占位与队列；队列重排/删除/清空确认保持 |
| `MusicMiniPlayer` | 60 pt 高、左右 12 pt、16 pt 圆角、surfaceContainerHigh；继续使用 readerPlacement、同一会话和拖动/停靠/收起规则，位置在 80 pt 底栏上方 |
| `NetworkSourceManager` / `SourceEditor` | 来源卡片表面和主题表单；SecureField、连接测试、协议锁定、写权限、发现、保存、备用地址审批、身份重绑定确认全部保持 |
| `RemoteCatalogView` / `TransferPanel` / `ArchiveBrowser` | 主题目录/任务行、胶囊搜索、主题封面/空态、进度及原暂停/恢复/删除/下载/上传能力；无新增网络或文件执行器 |
| `BackupSettings` / `RestorePreview` | 主题表单、主导出按钮、密码区/摘要/分区/危险确认；`.lvbackup` 密码格式、实际导出、恢复与回滚不变；独立文件关联导入 sheet 也注入 AppTheme |
| `DiagnosticsView` | 主题运行主按钮/状态行；实际探针和 9 字段白名单不变 |
| 阅读器外围 | HUD 容器着色；滤镜主题表单、缩略图主题占位/选择、目录自绘搜索、属性主题表单与完成按钮。画布背景、核心手势、自动连翻与生命周期连接保持 |
| 视频外围 | 音轨/字幕/章节选择和队列表面统一；视频画布、字幕遮罩与沉浸式 HUD 继续按播放器自身规则显示 |

## 验证与保护边界

- 版本统一为 `MARKETING_VERSION=1.1.1` / `CURRENT_PROJECT_VERSION=7`；诊断常量、既有版本断言、IPA 产物校验与 README/当前文档同步。
- 新增 `verify_ui_consistency()` 的 UI-01～UI-25 门禁，并用四栈路径/保活和两种导航控件的实际接线替换旧的 NavigationSplitView/TabView 字面量要求。所有旧安全、架构、依赖、权限及构建门禁保留。
- 17 项新增 XCTest 验证精确 Android/基准色、AMOLED/默认背景优先级、Solarized、系统/显式模式、69 色板对比度、用户配置兼容、阅读器主题契约、搜索历史授权、锁定内容前台重绘、build 7 和 9 字段白名单。
- 本地执行 `swift test -Xswiftc -warnings-as-errors`（WSL Swift 6.1.2）；`python scripts/verify-ios.py` 与 `python -S scripts/verify-ios.py`；全部 `scripts/*.sh` 的 `bash -n`；129 个 App/Core 实现文件的 Swift 5 模式 warnings-as-errors frontend 语法解析。**最终实测原始输出**分别为 `ui-build7-swift-test.txt`、`ui-build7-windows-verification.txt`、`ui-build7-bash-syntax.txt`、`ui-build7-swift-syntax.txt`。
- 核心阅读器 `ReaderCanvas/ReaderGestures/ReaderSession/AutoTurnDriver/ReaderRules/AutoTurnMachine` 无改动；`ReaderScreen` 仅替换三个外围容器背景。AMSMB2 4.0.3、MobileVLCKit 3.7.5、Config 两个锁文件、target 级 Werror 与 xcodebuild -list 三个锁参数保持；备份/回滚、应用锁、诊断字段及五条精确连翻文案保持。

本地 Swift 测试通过不能证明 SwiftUI 的 Apple SDK 类型检查或像素效果通过；4 项原有 Linux 平台跳过仍须由 macOS 测试覆盖。本批未运行 Xcode、未生成新 IPA、未做 iPhone/iPad 截图或实际触摸验收。

最终实测：WSL Swift 6.1.2 执行 391 项 XCTest，387 通过、4 项原有平台跳过、0 失败，耗时 8.978 秒；编译日志 0 warning / 0 error。普通 Python 通过 33,686 项门禁，`python -S` 通过 33,683 项（差异为可选 PyYAML 独立解析器）；652 个中英唯一键、占位符和五条精确连翻文案通过。3 个 Bash 脚本语法检查及 129 个 App/Core 实现 Swift 文件的 Swift 5 / warnings-as-errors 语法解析通过。

后续云编译需检查 0 error / 0 warning、374+ 原测试与新增测试、锁文件不漂移、两个动态框架及最终 IPA 权限/版本/SHA256。设备按规范第十七节覆盖空/有媒体/仅音频视频/搜索/多选、四栈重选与长按、来源和恢复确认、迷你条、阅读器进退，以及全部 10 种主题和 iPad 600 pt 分屏断点。尺寸容差：胶囊/底栏/指示器 ≤1 pt，手机边距 ≤2 pt，按钮中心 ≤4 pt，颜色每 RGB 通道 ≤3。
