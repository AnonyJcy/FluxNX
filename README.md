<p align="center">
  <img src="docs/assets/fluxnx.svg" width="800" alt="FluxNX">
</p>

<h1 align="center">Switch Play</h1>

<p align="center">
  <strong>在 iPhone 和 iPad 上直接构建、运行你自己的 Nintendo Switch 游戏。</strong><br>
  中文游戏库 · 手柄导航 · Metal 4 · 无需 JIT
</p>

<p align="center">
  <a href="#快速开始">快速开始</a> ·
  <a href="#性能怎么选">性能预设</a> ·
  <a href="https://github.com/AnonyJcy/FluxNX/releases">发行版</a> ·
  <a href="docs/README.md">技术文档</a> ·
  <a href="https://github.com/AnonyJcy/FluxNX/issues/new/choose">反馈问题</a>
</p>

**FluxNX 是 Switch Play 的开源仓库。** 项目基于 [iBuilderNX](https://github.com/Absenti/iBuilder) 独立开发。安装应用后，游戏转换就在设备上完成，无需用电脑逐款处理。Switch Play 会提前处理游戏的 ARM64 代码，并通过 Metal 4 渲染画面。

我们把改进重点放在了拿起手柄之后的体验。比如，给整个游戏库选好「均衡模式」，只为常玩的动作游戏切到「帧率优先」。下次拿起手柄，横屏翻到那张封面就能启动，不必每次重调。

> [!IMPORTANT]
> 项目仍在实验阶段。不同游戏的启动、画面和性能表现可能不同。仓库不提供游戏、密钥或固件，请只使用自己合法导出的内容。

## 从游戏库到游戏里

- **横屏翻封面。** 左右切换游戏时，背景跟随封面变化。用手柄就能打开详情、切换设置和启动游戏；改用触屏时，按键提示会自动收起。
- **用中文找游戏。** 优先保留你手动改过的中文名，再查找游戏自带的简繁中文标题和本地名称库。没有对应译名就显示原名，不改动文件名或存档路径。
- **启动时预热，游玩时少等。** 默认预热全部已知图形管线，后续启动复用缓存。可以查看上次预热时索引了多少条管线、实际新编译了多少条。首次遇到的新特效仍可能需要临时编译。
- **看清游戏实际跑了多少帧。** 游戏内分别显示「游戏 FPS」和「输出 FPS」，还能查看平均帧间隔、GPU 耗时与应用内存占用。退出时会提醒你先在游戏中保存进度。

## 快速开始

> **从 Switch Play 1.0.2 及更早的同标识版本升级：** iBuilder 0.2.8 更换了引擎和着色器链。先备份存档，再用同一签名身份覆盖安装，别卸载旧版。每款游戏都要重新构建一次；独立导出的游戏还要重新导出并覆盖安装。

| 准备项 | 要求 |
| --- | --- |
| 系统与硬件 | 构建和运行游戏需要 iOS / iPadOS 26 或更高版本，以及支持 Metal 4 的设备（A14 及更新的 A 系列，或 M 系列）。 |
| 内存与空间 | 建议至少 6 GB 运行内存。游戏本体以外，还要为着色器和缓存预留空间，构建前可在游戏详情中查看估算。 |
| 安装方式 | 使用 SideStore、AltStore 或其他能保留 `increased-memory-limit` 权限的签名工具。 |

**从旧版迁移：** 从 1.0.0 起，Switch Play 使用独立的应用 ID `io.github.anonyjcy.fluxnx`。它可以与旧版并存，但不会自动读取旧版的存档、游戏或设置。请先备份存档，在新版确认进度可用后再考虑卸载旧版。

1. **安装 Switch Play。** 查看 [FluxNX 发行版](https://github.com/AnonyJcy/FluxNX/releases)。如果还没有正式版，可按下方的[构建说明](#构建应用)自行打包。测试构建不会加入 SideStore 更新源。
2. **导入密钥和游戏。** 在设置中导入自己主机的 `prod.keys`，再从「文件」、iCloud 云盘或 NAS（SFTP）选择游戏。支持 NSP、XCI、NSZ 和已解包的游戏目录，也可以添加[更新与 DLC](docs/DLC.md)。
3. **首次构建。** 在游戏库选中游戏，检查可用空间，点击「开始构建」。多款游戏可以排队处理，构建支持暂停和继续。
4. **启动游戏。** 构建完成后从游戏库直接启动。可以接手柄，也可以调整触控按键的位置。需要独立安装时，参阅[导出单款游戏 IPA](docs/EXPORT-LIVECONTAINER.md)。

## 性能怎么选

在「设置 → 全局游戏预设」为整个游戏库选一档。某款游戏有不同需求，就在它的详情页单独修改。**单款游戏的预设和手动设置优先**，选「跟随全局」即可重新使用全局预设。

| 预设 | 适合的场景 | 渲染与帧率目标 |
| --- | --- | --- |
| 均衡模式 | 第一次尝试一款游戏 | 75% 渲染，MetalFX，目标 30 FPS |
| 稳定优先 | 想保留游戏分辨率，不使用插帧 | 保留游戏分辨率，目标 30 FPS |
| 画质优先 | 更看重文字、远景和画面细节 | 主机模式，100% 渲染，沿用游戏原生帧率 |
| 帧率优先 | 更看重操作响应 | 75% 渲染，MetalFX，目标 60 FPS |
| 节能模式 | 想降低长时间游玩的图形负载 | 59% 渲染，轻量纹理，目标 30 FPS |
| 插帧流畅 | 想让兼容的 30 帧游戏看起来更连贯 | 75% 渲染，目标从 30 FPS 插帧至 60 FPS |

这些是设置目标，不是实测保证。**插帧不等于原生 60 帧**：游戏本身仍以 30 FPS 为目标，仅兼容的 NVN 游戏可用，也可能增加输入延迟或产生重影。

**宁愿启动多等一会儿？** 在「设置 → 启动预热」保留默认的「完整」。想尽快进游戏，可以选择「快速」，只预热已知管线的 5%；「智能」则根据管线清单大小决定预热比例。单款游戏也能单独设置。

## 已有游戏怎么省空间

打开「游戏详情 → Mod 与文件 → 压缩为分块 NSZ」，直接处理已经导入的 NSP 或 XCI，无需重新导入。应用按 256 KiB 分块压缩，逐块校验，并尝试更新已构建游戏的文件引用。压缩期间需要额外预留约一个原文件大小的空间。

- **NSP**：节省不足 5% 时保留原件。压缩成功后，只有通过校验、完成引用更新并确认源文件可安全删除，才会移除原件。
- **XCI**：NSZ 只保存卡带镜像中的安全分区，因此保留原始 XCI。两份文件会同时占用空间。
- **着色器翻译缓存**：可设置容量上限，或手动裁剪，优先清理最久未使用的条目。

## 构建应用

`main` 是稳定分支，`dev` 用于开发和测试。以下步骤生成的是 **Switch Play 应用本身**，不需要提供游戏、密钥或签名证书。

<details>
<summary><strong>没有 Mac：通过 GitHub Actions 构建</strong></summary>

1. 在有工作流运行权限的仓库打开 **Actions → Build IPA → Run workflow**。没有写入权限时，先 Fork 本仓库并在自己的仓库中启用 Actions。
2. 选择要构建的分支。`tag` 填写 `v` 加上该分支 [MARKETING_VERSION](ios-app/project.yml) 的值，例如 `v1.1.0`。保持 `publish` **不勾选**。
3. 构建成功后，在该次运行的 **Artifacts** 中下载 IPA。构建依赖可用的 Xcode 和上游引擎资源；构建产物不等同于正式发行版。

[查看本仓库的 Build IPA 工作流](https://github.com/AnonyJcy/FluxNX/actions/workflows/build-ipa.yml)

</details>

<details>
<summary><strong>有 Mac：从源码构建</strong></summary>

准备 Xcode 27、Rust（`aarch64-apple-ios`）、.NET 9 SDK、Python 3、CMake、XcodeGen 和 ldid。在仓库根目录执行：

```bash
./scripts/fetch-deps.sh device --app-only
./scripts/make-next-base.sh
IBUILDER_ENGINE_NEXT=1 ./scripts/build-host.sh device
./scripts/package-ipa.sh device
```

本地构建引擎还需按[构建文档](docs/BUILDING.md)准备引擎依赖与字体。GitHub Actions 使用校验过的官方 0.2.8 引擎资源，保留离线管线清单。部分脚本、构建产物和文档沿用 iBuilderNX 名称，设备上显示的应用名称是 **Switch Play**。

</details>

## 反馈与贡献

[报告问题](https://github.com/AnonyJcy/FluxNX/issues/new/choose)时，请附上设备型号、系统版本、应用版本或提交号、游戏版本、所用预设和复现步骤。遇到卡顿时，请说明是首次进入场景时发生，还是每次经过都会发生。

提交前请[检查并脱敏日志](docs/DIAGNOSTICS.md)，不要上传游戏文件、密钥、证书或存档。安全问题请按[安全策略](SECURITY.md)私下报告。欢迎阅读[贡献指南](CONTRIBUTING.md)和[技术文档](docs/README.md)。

## 致谢与许可

- [Absenti / iBuilderNX](https://github.com/Absenti/iBuilder)：本项目的直接上游，提供 iOS 应用、Rust 构建流程和设备端游戏转换能力。
- [seedds / nxnative](https://github.com/seedds/nxnative)：ARM64 运行环境、系统服务与 Metal 图形层。
- [LNPANDY / NX2Apple](https://github.com/LNPANDY/NX2Apple)：基于 nxnative 的引擎改进和补丁集。
- 感谢 Ryujinx 着色器翻译器、SPIRV-Cross、glslang、zsign、OpenSSL、zstd 等项目的作者与贡献者。

本分支已合入 [iBuilderNX 0.2.8](https://github.com/Absenti/iBuilder/releases/tag/v0.2.8)，整体按 [GNU GPL v3 或更高版本](LICENSE) 分发。原项目版权所有 © 2026 Absenti，0.2.7 及此前版本仍按 MIT 许可提供。组件许可和署名见[第三方声明](NOTICE.md)与[许可证目录](licenses/)。

Nintendo 和 Nintendo Switch 是任天堂的商标。本项目与任天堂、Apple 及游戏发行商无关联，未获其授权或背书。
