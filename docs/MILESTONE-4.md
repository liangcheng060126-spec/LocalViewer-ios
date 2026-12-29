# Milestone 4 — 1.1.0 (6)

本批在 M3 绿编提交 `145a3b7a7c` 上实现，日期 2026-12-29。修改范围仅为 iOS 仓 `ios-custom`，不推送，不操作 Android 或 ADB。最终验收表见 [ANDROID-PARITY.md](ANDROID-PARITY.md)。

## 已接线的功能

- 设置 → 备份与恢复：设置、书库元数据、历史/搜索、阅读/播放进度、收藏、来源、音乐列表/队列分区选择；默认加密且排除历史和凭据。Files 选择 `.lvbackup`，系统文件导出可存到 Files；系统“打开方式”进入同一恢复页。
- 口令只存在操作内存和 SecureField，不写日志、UserDefaults、报告或导出文件。凭据仅在用户勾选且启用口令加密后从 Keychain 读取；账号、密码和 Token 一同封入加密载荷，不作为来源 JSON 的字段。
- 校验完成后显示每分区条数、凭据数量、缺少原媒体的数量；支持再次缩小分区选择和合并/覆盖模式，必须点击确认才恢复。元数据恢复不复制媒体，不移动/删除已有 Library/Trash 内容；相同 UUID 的指纹不匹配时拒收，同一现存文件保留实际源文件名、格式和回收站位置。
- 恢复在首次挂起前取得独占权；有未完成传输或无法确认传输状态时明确拒绝，不取消任务、不清理上传暂存或下载缓存。原文件总量、回滚编码大小、目标序列化文件和可用磁盘空间均先检查，再关闭播放与提供方并冻结提交。所有目标文件、偏好和将修改的凭据有加密回滚快照；成功加载新状态后才移除日志及对应 Keychain 密钥。
- 启动时先恢复未完成日志，再创建 ReaderPreferences/网络工作区/播放会话/书库。回滚失败保留日志和设备专属 Keychain 密钥、冻结写入，显示固定恢复提示；恢复重试不要求把口令或路径贴给开发者。
- Stage 1 原始 Codable JSON、独立 progress.json、UUID、来源名、指纹、字符/章节/页锚点、ComicInfo、回收站状态保留。先恢复原操作日志，再读取/校验两个旧索引；首次写新索引前保留 `stage1-original-*` 副本。已有 M1 迁移标记阻止清空后的历史复活。新迁移标记原子写入，重复执行不重复导入。
- 原有 UserDefaults 阅读模式、独立图片/TXT 连翻记忆、共享速度键不改名、不重置。旧 EPUB 正文/图片模式位置在成功写入独立 `reader-mode-progress-v1.json` 后迁出 UserDefaults；失败保留原值。备份将这部分作为进度分区处理，而非带路径的普通偏好。
- 历史总开关、内容类别、按来源开关在实际落盘点联动，含 Plex 音乐与媒体。关闭总开关不更新 Book.lastRead、目录、媒体、搜索记录；阅读位置独立保留。清空总历史经确认同时清搜索与 Book.lastRead。
- 自动音乐队列也检查总开关、媒体和来源授权；远端播放描述在禁止历史时只留内存，解析播放仍可用。用户主动保存的播放列表和收藏保持独立。
- Files 与远端只读能力、默认禁止隐式 HTTP、备用地址显式批准、跨源认证剥离、设备专属 Keychain 延续 M2 规则。恢复的备用地址审批一律撤销；旧凭据仅在 UUID、地址、协议、原账号代次、服务器、用户、共享目录、子目录与域全部一致时保留，防止同地址跨账号复用。Files 书签不导出，新来源需重新授权。
- 失活前独立 UIWindow 遮挡所有展示层，提供关闭/模糊/完全遮挡；可选设备密码/生物识别应用锁及立即/1 分钟/5 分钟延时。使用 LocalAuthentication，并加入中英 Face ID 用途说明。iOS 无通用公开 API 保证阻止所有截图。
- 服务器自动封面和持久封面缓存独立开关，获取前、异步结果返回及缓存写入前重新检查。禁用缓存停止读取/写入；已有缓存可在高级设置清理。
- 离线诊断新增 EPUB、ComicInfo、主题/目录、WebDAV、媒体目录、Range、CUE、SRT、PBKDF2/AES-GCM/篡改拒绝、迁移探针；AMSMB2/MobileVLCKit 只检测已加载状态。手势、真实 SMB、PiP、锁屏、HDR、耳机仍独立标记 `untested`。所有字段仍为既有九项白名单，探针值只能来自固定枚举。

## `.lvbackup` v1 格式

| 内容 | 规格 |
|---|---|
| 魔数 | 8 字节 `4C 56 49 4F 53 42 4B 01`（LVIOSBK + 版本） |
| 头 | 魔数 + 1 字节模式 + 16 字节 salt + 4 字节大端迭代次数，共 29 字节 |
| JSON | `schemaVersion: 1`、导出时间、分区选择与强类型分区载荷；深度最多 64 |
| KDF | PBKDF2-HMAC-SHA256，600,000 次，随机 128-bit salt，256-bit 密钥 |
| 口令门槛 | 12–1024 个 UTF-8 字节、至少四种不同字符、非空白、无 NUL；不将此门槛等同于熵保证 |
| 加密模式 1 | 256 KiB 明文分块；每记录 4 字节大端 combined 长度 + AES-256-GCM combined |
| combined | 12 字节独立系统随机 nonce + 密文 + 16 字节 tag |
| AAD | 29 字节原头 + 4 字节大端块序号 + 1 字节类型（0=数据，255=结束） |
| 完整性 | 最后必须有经过认证的零明文结束记录；重复、乱序、截断、附加数据均拒绝 |
| 未加密模式 0 | 全零 salt、迭代 0、可读 JSON + 32 字节头/JSON SHA-256；摘要只检测损坏，不证明发送者身份；禁止凭据分区 |
| 上限 | 文件最多 64 MiB；JSON 预留 16 KiB 用于分块开销；分区数量、UUID、路径、枚举、进度范围另有限制 |
| 平台 | iOS/macOS：CryptoKit + CommonCrypto；Linux XCTest：系统 OpenSSL EVP/PBKDF2 C 桥接；零远程 SwiftPM 依赖 |

文件不包含密码或派生密钥，口令由用户另行保存。加密覆盖整个载荷，包含选择的整个凭据区。头和分块序号也受认证。随机 nonce 不复用导出的归档位置或资源 ID。

## 恢复事务与故障范围

`RestoreTransaction` 只允许九个固定数据文件名；不接受归档指定目标路径。回滚内容包括原文件字节、原文件缺失状态、偏好白名单、受影响来源的旧凭据。快照用独立随机 256-bit 密钥加密，密钥以 `AfterFirstUnlockThisDeviceOnly` 存 Keychain，磁盘日志不含明文凭据。回滚先校验 GCM 标签和文件白名单，再写回；任何恢复参与方失败都保留日志。单文件使用 `.atomic`，多个文件/偏好/Keychain 通过日志实现应用级事务和进程中断恢复。此设计不声称文件系统、UserDefaults 和 Keychain 存在同一个系统原子事务。

测试逐一注入九个文件及私有状态提交点失败；验证所有原字节恢复、缺失文件恢复缺失、错误密钥不触碰私有状态、回滚自身失败后重试成功。真实设备断电、磁盘耗尽、Keychain 锁定仍需最终 iPhone 验收。

## 本地验证与尚未完成的验收

build 6 最终实测：WSL Swift 6.1.2 执行 374 项 XCTest，其中 370 项通过、4 项原有平台跳过、0 失败，耗时 7.236 秒。原 317 项测试保留，新增 57 项最终审计业务回归；仅原版本断言同步为 build 6。编译日志无 warning/error。普通 Python 与 `python -S` 预检、三个 `scripts/*.sh` 的 `bash -n` 全通过，检查总数以 `m4-final-fix-windows-verification.txt` 原始输出为准。

本地通过 642 个中英唯一键、0 重复键、占位符一致及五条精确连翻文案检查；127 个实现 Swift 文件通过 warnings-as-errors frontend 语法解析（不等于 Apple 类型检查）。当前实测输出是 `m4-final-fix-swift-test.txt`、`m4-final-fix-windows-verification.txt`、`m4-final-fix-bash-syntax.txt`、`m4-final-fix-swift-syntax.txt`，`windows-verification.txt` 汇总本轮结果；原 `m4-*` 文件保留为 build 5 历史记录。Linux 系统不具备 Apple Compression 和部分旧中文编码，四项原有测试明确跳过，不能算为 Apple 平台通过。

## build 6 最终审计修复

完整逐项对照和第五节回归映射见 [M4-FINAL-AUDIT-FIXES.md](M4-FINAL-AUDIT-FIXES.md)。应用锁采用明确的 locked/authenticating/unlocked 状态及认证请求代次；冷启动首帧即遮挡，后台快照与认证状态分开，异步刷新不得将后台误判为前台。既有业务视图保持生命周期，锁定期间隐藏、禁止点击及辅助功能访问。

真实图库/历史/系列/回收站键、应用书库根目录、ZIP/CBZ/TAR 成员进度及全部 12 个 UI 长按速度统一往返。恢复后的缺失媒体按指纹匹配，通过书库日志补齐原件，保留 UUID、阅读位置及收藏；同名、改名、目录、远端下载共同入口及两类中断均有文件可读性回归。

自动导航、滚动锚点、播放标签和播放封面落盘服从历史授权及原请求代次，禁止期间的临时状态不会在重启历史后补写；主动收藏、列表与独立阅读位置仍保留。分区交叉关联只在共同授权时覆盖，未选分区保留其必需的来源定义，预览显示将覆盖/删除的关联数；嵌套 Book 递归剥离未选历史/进度，音乐合并保留现有队列。

来源、书库关联、远端播放索引、音乐队列与列表共用 64 MiB 有界结构读写，恢复先验证最终文件；五类超过原冷启动限制的文件均执行落盘后冷读取回归。删除来源同步清理播放索引，兼容遗留孤立记录。旧版长 PDF 及 64 MiB TXT 位置无损；两份旧索引不一致时按文件修改时间确定版本（较新的 library 优先，包括回退阅读），两份原字节保留；EPUB 模式位置合并后再次检查总数，失败不改原文件或旧键。

导入/导出口令分离，文件代次绑定解码和预览，有界读取在后台并持有安全作用域直到完成。构建脚本对最终 IPA 内 base/en/zh-Hans 的 Face ID 与本地网络声明逐项校验；本机只跑过二进制 plist 的正/反例夹具，尚无本轮 IPA，不能称为成品 IPA 已验收。

迁移资源另由 `a9a257de20` 的实际 Stage 1 Book/ReadingProgress/枚举定义经 Swift 6.1.2 编码生成，保存在 XCTest Fixtures 中，并与独立旧 JSON 结构交叉核对。样本内容是合成数据，不冒充用户手机上提取的真实书库；实际 488 KiB App 覆盖升级仍待 iPhone 验收。

本批没有 macOS/Xcode/iPhone，因此 M4 Apple CryptoKit/CommonCrypto 分支、SwiftUI/UIKit 类型检查、LocalAuthentication 和最终 IPA **待主控终审后推送 Codemagic 实编**。不得将 Linux Core 测试、Swift 语法解析或静态预检写成 M4 iPhoneOS 编译通过。M3 已获主控提供的绿编记录：254/254、123 Swift 文件、两框架 arm64/@rpath 审计通过，IPA 18.48 MiB，提交 `145a3b7a7c`。

以下仍是明确未实现项：Android LVB/SQLite/DataStore 整包互导、RAR/7z 后端、MOBI/AZW、文件型 ISO/DVD/BD 导航、PDF 原始图像提取、独立 RAW/JXL/JXR 后端、Android 同算法 HDR/DoP/USB DAC 独占、服务器历史双向同步与内置 VPN/AList 服务。它们没有可点击的假恢复入口，也不计入本批完成数量；完整对照见 ANDROID-PARITY.md。
