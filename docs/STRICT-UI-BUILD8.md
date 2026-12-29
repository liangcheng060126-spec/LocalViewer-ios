# LocalViewer iOS 1.1.2 (8) 原版 UI 修复

实现基线为 iOS `625e8e6943`，只读对照 Android `1.14.28.1`（`c4c5921d4e`）及仓外的 11 节严格转译规范。此文记录源码改动与本地验证范围，不代表 Xcode 编译或设备截图验收。

## 第一阶段：主题与呈现基础

- 新安装默认 `system / 0 / 0`。浅色背景 `F9F8FE`、容器 `EEEDF3`、主色 `4D5C93`、导航指示器 `DFE1FA`。深色独立输出 `2A2A2A / 303030`，不再进入 Glacier Mist 的移位路径；`surfaceVariant / surfaceDim / surfaceBright` 分别为 `3A3A3A / 222222 / 3C3C3C`。
- 69 组内置色板、原始五色、Oklab 算法、Solarized 编号配对保留。旧 `22/21` 精确色值测试改为显式配置，继续覆盖原值。
- `ThemePersistence` 只在首次启动迁移旧完整六字段默认指纹。用户编辑与备份恢复记录独立来源；`reload()` 不记为用户选择，也不运行迁移。损坏、缺字段或错误类型的原始数据保留。build 7 未记录编辑来源，因此曾手动恢复到六字段旧默认值的用户与未编辑用户无法区分，这类数据仅迁移一次。
- `#0` 的深色强调色使用固定 M3 靛蓝配对（`B8C4FF / 35447A / 424659`），不借用 `#21`。规范已指出缺少原 Android 设备深色动态取色样本；这些强调色不能称为已完成设备逐通道校准。
- 补齐 inverse / error 角色，导航选中图标使用原版 `primary`。M3 Switch 使用 52×32 轨道、16/24 滑块，保留 Toggle 辅助功能语义与禁用状态。
- 删除 `LVSheetSurface`、固定 320 高度和三项 `LVActionSheet`。`LVDialogHost` 在根视图内呈现居中 Basic / Alert / Network / Task 和阅读器底单。遮罩覆盖安全区，正文避让键盘；底层暂停点击与辅助功能访问。嵌套确认保留原编辑视图状态，避免备份预览和输入被销毁。
- 真正底单只裁顶部角；内容裁剪和延伸至 Home Indicator 的实体背景分开。自有弹窗不创建 UIWindow，不改系统 sheet 外观、不遍历 UIKit 父视图，保留隐私控制器原有 `.alert + 1` 覆盖窗口。

## 第二阶段：来源完整流程

| 原版源码 | iOS 实现与接入 |
|---|---|
| `LocalSourceAccess.kt / AddMediaSourceDialog` | 居中、24 圆角、十项原顺序；16 内边距、8 项间距、14 选项圆角、36 图标底座、14/12 字号、右下取消 |
| `SourceAccessOption / CatalogSourceIcons.kt` | Material 路径及 OPDS/Plex/Jellyfin/Emby/Navidrome 原自定义路径；OpenList 使用原 XML 矢量路径 |
| `NetworkSourceChooser` | 图库：OPDS、Plex、Jellyfin、Emby、Navidrome；浏览入口前置 SMB。一次点击进入固定协议编辑器 |
| `LocalSourceAccessDialog` | 设备媒体、设备音乐、媒体文件夹、文件文件夹；图库模式提供“仅浏览”开关，角色传入实际授权保存，重新授权保留原角色 |
| `NetworkSourceEditDialog.kt` | 24 横向留白、最大560宽、24内边距、24字号标题、可滚动正文、固定取消/测试/保存；窄屏操作换行 |
| `SmbEditUi.kt` | 名称、主机、445端口、备用能力说明、共享/路径、匿名、用户名、密码、域；拆分 share/subpath 后提交给现有 AMSMB2 Provider |
| `WebDavEditUi.kt` | WebDAV/OPDS/五种目录服务专用标题和字段；匿名隐藏凭据；WebDAV 路径前缀作用于真实请求根目录；OPDS 身份改变另存来源 |
| Plex 绑定 | 沿用真实 PIN、浏览器关联、检查登录、服务器选择和 Token/Keychain；保留服务器身份重绑定确认 |
| iOS 平台接入 | Photos 使用 PHPicker，先复制 provider 临时文件再交给真实导入，导入结束清理副本；设备音乐使用音频 Files 选择；文件夹/文件沿用 security scope；备份直接打开 BackupPicker，关闭后进入真实验证/恢复预览 |

OpenList 在 iOS 映射为“连接 OpenList（WebDAV）”。相册和设备音乐副标题明确说明 iOS 选择方式。SMB/WebDAV 不具备现有目录服务的同等备用地址身份校验，显示能力说明，不伪造可保存的备用字段。Plex Home 用户切换仍是明确缺口；现有 PIN 账号绑定不等于 Plex Home PIN 身份切换。

Jellyfin/Emby/Navidrome 保留原版“测试连接”开关位置；iOS 为保持此前的保存前连接与身份校验边界，该开关固定开启并说明原因，测试按钮也继续执行真实 Provider。Material Filled/Outlined 图标从本机 AndroidX Compose Material Icons 1.7.8 原依赖中读取，服务图标来自原 Kotlin，OpenList 来自原 XML；未用近似重绘替代。来源哈希记录在 `material-icons-build8.json`，随包附 Apache-2.0 声明。

## 第三阶段：主题预览与核心页面

- `ThemeSelectorDialog.kt`：共享透明 Task 对话框，在图库背后实时显示配色变化；多彩主题、网格卡片、50～200步长10网格大小、主题/深色主题菜单、深色模式和上/下页。菜单过滤 Solarized 配对，循环跳过 `-1`；深色跟随主题时操作浅色色板。网格卡片与布局分开持久化并纳入备份校验。纯黑和默认背景开关归通用设置，在多彩关闭时显示。
- 图库：恢复专属菜单、分区标题切换与分组快捷操作，去掉四个常驻分类胶囊；最近打开/收藏按当前网格或列表展示；不再把任意网络来源当作图库扫描源。搜索空结果使用原版“未找到媒体/视频”。音乐恢复音乐/艺术家分区，保留专辑、收藏和播放列表业务。
- 导航：顺序图库/浏览/历史/设置，Material 图标、56×32指示器、80底栏/导航轨，600断点；搜索56高度、双层边距及大平板横屏边距。主色选中图标遵从原版，不再自动切换成容器前景。
- 浏览：普通顶栏及图库源/文件夹/网络/WebDAV/管理源五个操作，按存在数据展示存储/网络/文件夹，默认列表；来源长按收藏。侧边窗口入口继续通过浏览重选/手势可达。
- 文件夹/网络目录：单条标题/原位搜索顶栏、返回/搜索/模式/刷新；目录偏好保留，展示顺序自动/媒体/图库/音乐/视频/文档/文件夹，不改变持久化编号。网络目录仍调用真实 Provider 分页、上传和下载。
- 网格/列表：列表移除独立圆角卡片，保留16横向和8纵向内边距；封面保持媒体比例；网格卡片开关独立；页数角标使用右上 `error/onError`。
- 历史：原版分类展示编号 `0,3,4,5,1,6,7,8,2`；左侧直接切换共享布局，清空使用居中确认、“清除所有阅读历史？”/“全部清除”，保留原隐私写入守卫。
- 设置首页：通用、源、隐私、下载、高级、关于六个连续偏好，移除三个自造分组与箭头。视频/音乐入口归通用，备份归高级；旧设置路由继续解析。管理源直接呈现图库、文件夹、SMB、WebDAV、网络服务五分区及复制/编辑/移除。
- 中文/英文同步维护，来源和主题文案从 Android zh-rCN/base 资源读取；iOS 适配与缺口在本文件明确记录。原五条连翻精确文案未改。

## 第四阶段：其他弹层与边界

- 阅读目录、设置、缩略图、滤镜、元数据与长按菜单使用真实底单；设置/照片墙按规范采用透明遮罩、70%/平板设置50%/横屏全高/40页照片墙全高。未改 ReaderSession、ReaderCanvas、ReaderGestures、AutoTurnDriver、AutoTurnMachine。
- 音乐展开视图绑定原会话，队列嵌入展开区，删除嵌套队列 sheet；迷你卡片使用 High、3阴影（阅读0）、48触控区。播放列表保存/清空使用居中对话框。
- 视频轨道/章节/队列使用记录触发按钮几何位置的弹出菜单，Container底色、12圆角、最大360宽、8边界、8阴影。字幕文件选择保留系统控制器，移除350ms固定等待。
- 侧边窗口使用透明关闭区、High底色、28圆角、3阴影及手机/平板纵横屏比例，增加共享主题入口。传输通过透明 Task 对话框访问。
- 历史、批量删除、回收站、来源、远程新建/删除/下载、备份恢复及密码/错误统一走共享确认宿主；事务提交、Keychain、网络身份审批和只读限制沿用现有业务。
- 版本同步为1.1.2/8；未改 `Config/Package.resolved`、`Config/PlaybackVendor.json`、AMSMB2 4.0.3、MobileVLCKit 3.7.5、target Werror 和 `xcodebuild -list` 锁定参数。诊断仍为9字段白名单。

## 验证与后续验收

原391项测试保留，新增39项模型回归（主题角色/多彩分支/迁移及恢复/菜单循环/七协议路由/SMB与WebDAV路径/展示编号/对话框几何）。布局和路径测试属于隔离模型验证，不是 UIKit 渲染截图验证。

最终命令输出另存：`ui-build8-swift-test.txt`、`ui-build8-windows-verification.txt`、`ui-build8-bash-syntax.txt`、`ui-build8-swift-syntax.txt`。静态门禁将 build7 的三项底单/分组卡片断言换为更强的来源、迁移、隐私层级和真实媒体接入断言，并保留此前网络/备份/播放器守卫。

2026-12-29 最终实测：WSL Ubuntu 24.04 / Swift 6.1.2，以 Swift 5 模式执行 `swift test -Xswiftc -warnings-as-errors`，430 项执行，426 通过、4 项原有平台跳过、0 失败，9.010秒；Swift 编译/测试日志无 warning/error 诊断。703 组双语唯一键、占位符和五条连翻文案通过。普通 Python 与 `python -S` 门禁均通过；3 个 `scripts/*.sh` 的 `bash -n` 及157个 Swift文件（含 Package.swift / App / Core / Tests）frontend parse 通过。`git diff --check` 通过。原四项跳过仍是 Apple Compression 或宿主中文编码支持的差异，不计为 Apple 通过。

仍需由主线程推送本提交后在 Codemagic/Xcode16.4 编译，再对 iPhone/iPad 检查：添加媒体源和真实底单的 Home Indicator 像素、键盘及大字体、主题透明预览、导航图标、所有目录和音乐分区、系统选择器关闭交接、锁屏/后台切换、阅读手势/连翻、七协议实际服务、双引擎/PiP及加密备份恢复。Windows/WSL 不具备 SwiftUI/UIKit SDK，本批 frontend parse 和 Core XCTest 不代替 Apple SDK 类型检查或上述真机验收。
