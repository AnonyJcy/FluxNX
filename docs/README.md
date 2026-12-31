# FluxNX 技术文档

使用 Switch Play 请先看[快速开始](../README.md#快速开始)和[性能预设](../README.md#性能怎么选)。开发者可以从[架构总览](ARCHITECTURE.md)了解游戏从导入到启动的过程。

以下文档保留了上游 iBuilderNX 的英文说明和法语工作记录（标为 FR）。旧版性能数据只代表当时的设备和构建，不能用作当前版本的帧率保证。

## 应用与构建

| 要做什么 | 从哪里开始 |
| --- | --- |
| 打包 Switch Play | [GitHub Actions 与本地打包](../README.md#构建应用) · [构建依赖、测试与引擎配置](BUILDING.md) |
| 修改界面或翻译 | [SwiftUI、游戏库与构建队列](APP.md) · [本地化流程](LOCALIZATION.md) |
| 排查问题 | [获取诊断日志](DIAGNOSTICS.md) · [私下报告安全问题](../SECURITY.md) |
| 了解游戏文件 | [DirectArchive 原地读取](DIRECT-ARCHIVE.md) · [更新与 DLC](DLC.md)（FR） · [导出单款游戏 IPA](EXPORT-LIVECONTAINER.md)（FR） |
| 提交改动 | [贡献指南](../CONTRIBUTING.md) · [许可证与第三方声明](../NOTICE.md) |

## 引擎与性能

- [引擎宿主与补丁](ENGINE.md)：两套补丁的关系、重建流程、测试与 `DM_*` 选项。
- [同步上游引擎](ENGINE-UPSTREAM-SYNC.md)（FR）与[引擎及配置包更新](HOST-OTA.md)（FR）。
- [格式读取器更新](OTA-READERS.md)（FR）：解释器、工具和签名包。
- [引擎加速选项](ENGINE-ACCEL.md)、[MSAA 解析优化](ENGINE-LOOKAHEAD.md)与[无内存渲染验证](MEMORYLESS-PROOF.md)（FR）。
- [获取游戏配置](UPSTREAM-PROFILES.md)与[单款游戏调优](PERFORMANCE-TUNING.md)（FR）。
- [着色器预备](SHADERS-PREPARE.md)（FR）：启动前编译、缓存复用与验证方法。

## 代码参考

[流水线与 C 接口](reference/pipeline.md) · [配置推导与 NUP](reference/profile-and-nup.md) · [NSO 代码重写](reference/rewrite.md) · [着色器拆分](reference/shader-split.md) · [着色器构建](reference/shaders.md) · [汇编、签名与打包](reference/assemble-sign-pack.md) · [模组与金手指](reference/mods.md)

## 实验记录与配套工具

下列工具用于复现特定实验，常规打包无需逐个运行。记录中的命令和相对路径以仓库根目录为起点，部分实验另需 Mac 或指定版本的引擎源码。

| 工具目录 | 对应记录（FR） |
| --- | --- |
| [metal-oracle](../tools/metal-oracle/) | [Metal 加速选项](ENGINE-ACCEL.md) · [MSAA 解析与合并](ENGINE-LOOKAHEAD.md) · [无后备内存渲染验证](MEMORYLESS-PROOF.md) |
| [prepare](../tools/prepare/) | [着色器预编译与管线缓存验证](SHADERS-PREPARE.md) |
| [shaders-ocarina](../tools/shaders-ocarina/) | [单款游戏的着色器与设备端缓存测量](SHADERS-OCARINA.md) |
| [chain-port](../tools/chain-port/) | [着色器流水线移植](SHADER-CHAIN-PORT.md) · [v1.5.3 拆分](SHADER-SPLIT-PORT-v153.md) · [v1.5.4 流水线](SHADER-CHAIN-PORT-v154.md)与[拆分](SHADER-SPLIT-PORT-v154.md) |

另见[设备端 AIR 编译器设计](PLAN-ONDEVICE-AIR-COMPILER.md)（FR）和[上游发布流程](RELEASE-PIPELINE.md)（FR）。后者描述的是上游 SideStore 更新源与发布工具，**不是 Switch Play 的安装入口**。
