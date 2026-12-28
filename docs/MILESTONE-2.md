# Milestone 2 — 1.1.0 (3)

实施日期：2026-12-29。仓库 `E:/GPT/LocalViewer-ios-custom`，分支 `ios-custom`，基线 `95ef03d33b`。本次只提交本地，不 push，不操作 Android 仓或 ADB。蓝图第 2、4、6、9、10、11、12 节为实施依据。

## 业务入口与实现范围

浏览 → 网络来源，以及设置 → 源 → 网络来源，进入同一来源管理器。来源支持添加、编辑、连接测试、删除；保存先测试，再提交配置和 Keychain，修改或删除会取消本来源任务并关闭旧提供器。设置 → 下载、浏览 → 传输中心和远程目录工具栏均进入同一队列。

| 来源 | 接入的真实操作 | 写入边界 |
|---|---|---|
| WebDAV / AList / OpenList | OPTIONS、PROPFIND Depth 1、HEAD（不支持时用 GET Range 请求头探测并取消响应体）、GET、206 分块读取、MKCOL、PUT、MOVE、DELETE；本模块独立远程回收站及恢复 | 默认关闭；需用户开启、OPTIONS 方法检查、目录 privilege 降权和服务端逐次授权；恢复用 MOVE/Overwrite:F，不臆造非标准 RESTORE 动词 |
| SMB2/3 | 主机/端口、域、账号、共享、子目录；共享枚举、目录/属性、1 MiB 随机读取、缓存阅读、上传、移动、文件/空目录删除、失效连接重建 | 用户显式开启后用随机临时目录创建/删除核验；每次真实操作仍由服务器判权，不递归删除未经逐项确认的目录 |
| OPDS | Atom 1.2、JSON 2、分组、下一页、OpenSearch 描述和模板搜索、封面、MIME 识别无扩展名书籍、获取链接、下载书库 | 目录始终只读，后端也拒绝上传、改名、回收站、恢复、删除 |
| Plex | PIN 登录、账号服务器发现、手动 Token、machineIdentifier、媒体库、子目录、继续观看/最近添加/最近播放排序、分页、封面、原始媒体 Part URL | 目录只读；统一 MediaResource / PlaybackSource 为 M3 播放器提供瞬时 URL/headers |
| Emby / Jellyfin | 用户密码登录或 Token 验证、Users/Me、服务器 ID、Views/Items/Series/Season 目录、Resume、DatePlayed/DateCreated 排序、分页、封面、Static stream URL | 目录只读；备用地址须同时核对服务器与用户 ID |
| Navidrome / Subsonic | ping、随机 salt + CryptoKit Insecure.MD5(password+salt)、Artists/Artist/Albums/Album/Songs/Playlists/Playlist、CoverArt、stream | 目录只读；备用地址用原固定专辑 ID 及元信息指纹核对同一可访问媒体库，空库不批准备用地址 |

远程文件使用下载队列和有界磁盘缓存，再通过现有 LibraryStore 导入：CBZ、PDF、TXT、EPUB、图片均进入原阅读器，不新增模拟阅读页。下载书籍保留来源 UUID 的资源链接、分类历史和进度；导入副本在来源删除后仍可从本地书库访问。音视频本轮仍交给系统 Quick Look，M3 播放器不计为已完成。

## 安全、持久化和队列

- 来源 JSON 仅含地址、策略、服务器/用户内部 ID 和不透明凭据代次，不含用户名、密码或 Token。Keychain 使用 `kSecClassGenericPassword`，账户索引为 `sourceUUID:field`，可访问级别为 `AfterFirstUnlockThisDeviceOnly`；编辑事务失败会尝试恢复原凭据，删除会移除凭据与队列条目。
- 传输描述可能包含签名 OPDS/媒体 URL，因此整个队列描述存于每来源 Keychain 条目，不落普通 JSON、UserDefaults 或日志；本地仅保留私有上传快照、缓存文件及大小/ETag 元信息。重启后未完成任务恢复为暂停，须用户继续，不自动重放上传。
- 来源并发 1–8，可用于 AList/OpenList，统一队列全局上限 4；排队、进度、暂停/继续、取消、失败重试、重复下载去重、完成后书库登记均已接线。已取消/暂停的底层操作真正结束前仍占并发槽。
- Range 使用 Int64 半开区间，验证 Content-Range、总长、实际字节和 ETag/Last-Modified。文件变化丢弃旧片段；不支持 Range 时完整流式重下。单文件 1 GiB、缓存总量 2 GiB，活跃文件预留容量，旧缓存按修改时间回收。普通文件超过 100 MiB、归档超过 128 MiB 或未知大小，下载前确认。
- 上传使用本任务随机暂存名；WebDAV 可重写本任务暂存文件后 MOVE/Overwrite:F，SMB 上传暂存文件后 rename，避免恢复时覆盖其他文件。若最终提交结果不确定而目标已存在，则报告冲突，不能盲目覆写。
- HTTP 必须逐来源显式批准，包括局域网地址。HTTPS→HTTP 降级拒绝；跨 origin 或跳出批准服务路径剥离认证/Cookie/服务 Token 头及已知认证参数，最多 8 次跳转；变更请求不重定向。URLSession 为 ephemeral，关闭共享 Cookie、URLCredentialStorage、URLCache，Basic/Digest 使用系统挑战与默认 TLS 信任。
- 备用地址批准绑定来源 UUID、主/备用地址、账号不透明代次、服务器 ID、配置 revision。用户明确核验批准后才可切换，且用于同一实际提供器，后续下载也采用已批准路线。修改配置或重新绑定身份会清除批准。写操作不在故障后自动重放。
- 诊断仍只有固定字段及 ProbeStatus；新增纯离线网络策略/解析器/传输规则探针。SMB 互操作保持 `untested`，不发起启动网络探测，不输出地址、账号、书名、Token 或原始错误。

## AMSMB2 4.0.3 核实

| 项目 | 固定值 |
|---|---|
| Package URL | `https://github.com/amosavian/AMSMB2.git` |
| tag / revision | `4.0.3` / `1726aaaf7adf63d7d1d2a0c5d1b0e635028215c0` |
| libsmb2 gitlink | `aff9fa6ba9f41cfd3c15d184554601ec3f6d8d03` |
| 传递依赖 | swift-atomics `1.2.0`, revision `cd142fd2f64be2100422d658e7411e39489da985` |
| product / import | 动态 product `AMSMB2` / `import AMSMB2` |
| tools / 最低 iOS | 5.9 清单 + 6.0 专用清单 / iOS 13，App 保持 iOS 16 |
| App 设置 | Swift 5.0，Strict Concurrency minimal，不修改 ReaderCore Package.swift 依赖 |

实际通过 `git ls-remote`、固定 tag 递归 clone 和源码读取核对：`SMB2Manager(url:domain:credential:)` 为可失败初始化；`connectShare(name:encrypted:)`、`disconnectShare(gracefully:)`、`echo()`、`listShares(enumerateHidden:)`、`contentsOfDirectory(atPath:recursive:)`、`attributesOfItem(atPath:)`、`contents(atPath:range:progress:)`、`uploadItem(at:toPath:progress:)`、`createDirectory`、`moveItem`、`removeFile/removeDirectory` 的 async API 均用于真实适配器。`SMB2Manager` 官方 Codable 包含密码，所以本模块从不编码或归档 manager。

`Info.plist` 增加本地网络说明、真实 `_smb._tcp` Bonjour 声明及仅 `NSAllowsLocalNetworking` ATS 例外；说明有中英 InfoPlist.strings。不添加任意 UDP 组播 entitlement，不添加全局 NSAllowsArbitraryLoads。

构建恢复 `Config/Package.resolved` 并联网获取固定 checkout，前后语义核对全部 pins；检查 libsmb2 源文件和实际子模块 SHA。XcodeGen 只在 App target 链接/嵌入该 product。Release 后检查 `AMSMB2.framework`、CFBundleExecutable、单 arm64、IOS 平台、最低系统 ≤16、主程序/库 @rpath 和全部动态依赖、无签名及描述文件。实际 framework SHA-256/体积输出到 `embedded-frameworks.json`，与 IPA、SHA256SUMS 一起归档。

如果 Xcode 的 SwiftPM checkout 未初始化子模块，先保留失败日志；可在隔离的构建目录以同一 revision 递归克隆，核对 libsmb2 SHA，并以 XcodeGen 的本地 `packages.AMSMB2.path` 接入同一包。根测试包保持不变，不改用其他 SMB 库或更新版本。该备用路径需要单独云端实编；当前提交默认使用远程 revision 锁定路径。

## 本地验证与验收边界

最新原始输出见 `m2-windows-verification.txt`、`m2-swift-test.txt`。结构预检和 Shell 语法检查均为实际执行；完整 XCTest 使用临时 WSL Ubuntu 24.04 / Swift 6.1.2，以 Swift 5 语言模式、`-warnings-as-errors` 编译并运行。

保留原 104 个测试，新增网络策略、解析器、Range/队列规则三组共 **69 项**，总计 **173 项**。本地最终执行 **173 项、3 项跳过、0 失败，1.027 秒**；新增 69 项全部通过。Linux 缺少 Apple Compression 和旧中文编码，原两项 Deflate 测试及一项旧编码测试按既有平台规则跳过；这不代表其 macOS 重跑完成。原旧编码测试的非 Darwin 不可达 continue 已移到 Darwin 分支，测试断言不变。

还对实际非 UI 网络/队列源码做了 Swift 6.1.2、Swift 5/minimal、warnings-as-errors 的额外类型检查：只在临时 build 目录提供 Apple/SMB 接口的编译声明，用于发现自有代码错误；这些声明不进提交、不执行模拟业务，也不作为 Apple SDK 或 AMSMB2 链接验收。Swift 全仓另有语法解析。

尚未执行本批 Xcode 16.4、macOS 全量 XCTest、iOS SwiftUI/Security/Network 框架类型检查、动态链接/嵌入、IPA 产出，未连接真实 WebDAV/SMB/OPDS/Plex/Emby/Jellyfin/Navidrome 服务器或 iPhone。

必须如实保留的运行边界：

1. iOS ATS 仍可能阻止公网 HTTP 域名，即使用户在本来源批准 HTTP；不能用本地网络例外推断任意公网 HTTP 已获支持。
2. AMSMB2 4.0.3 官方共享枚举固定使用未加密 IPC 连接；要求 SMB3 加密时必须显式填写共享名，本模块拒绝降级枚举。
3. 任务为前台 URLSession/SMB 通道，未启用后台会话或宣称 iOS 常驻；系统挂起后可在恢复/重启后显式继续。
4. 普通远程书籍本轮先有界缓存并导入后阅读；尚未实现边下载边解析远程 ZIP/PDF 的阅读器随机 IO。媒体播放直流接口留给 M3。
5. 媒体服务器 progress/bookmark/scrobble 回写属播放器/后续隐私阶段，本轮不以空方法标记完成；现有源目录保持只读。

Codemagic 必须重点核对：Swift 6.0 专用 package 清单在 Xcode 16.4 的实际选取、libsmb2 子模块及 C 编译警告、swift-atomics 锁文件格式转换、动态 product 自动嵌入、`@Sendable` 和 SwiftUI 泛型推断、Keychain/本地网络真机授权，以及全部 104 项原测试和新增测试在 Darwin 上实际通过。不能以 WSL 或结构检查替代这些验收。
