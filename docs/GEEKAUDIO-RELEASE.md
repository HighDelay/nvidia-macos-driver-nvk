# GeekAudio NVK 驱动发行说明规范

适用于 GeekAudio 基于 HighDelay NVK 发布的驱动正式版及其修订。以 [3.0.5 修订 1](https://github.com/GeekAudio/nvidia-macos-driver/releases/tag/v3.0.5-geekaudio.1-stable) 为格式范例，[3.0.4 修订 2](https://github.com/GeekAudio/nvidia-macos-driver/releases/tag/v3.0.4-geekaudio.2-stable) 可供跨版本对照。正文维护在 GitHub Release 描述中。

## 标题与正文模板

标题使用 `GeekAudio NullMoth <版本> · 修订 <编号> / Revision <编号>`，tag 使用 `v<版本>-geekaudio.<编号>-stable`。下面的 Markdown 可复制到草稿。替换尖括号里的字段，保留顶部入口、章节顺序及英文小标题。

```markdown
[For Minecraft players · Zink OpenGL](https://github.com/HighDelay/nvidia-macos-driver-nvk#opengl-through-zink) · [Native Vulkan](https://github.com/HighDelay/nvidia-macos-driver-nvk#minecraft-native-vulkan)

### For Wine/Crossover native NVK, please read [this](https://github.com/HighDelay/nvidia-macos-driver#wine--crossover-native-vulkan)
### For MPV and applications that select a custom Vulkan library. [Setup guide](https://github.com/HighDelay/nvidia-macos-driver-nvk/blob/main/nvk/native-macos/APPLICATIONS.md).

本版基于 **HighDelay NVK <上游版本>**（`<上游发行提交>`）。<如有补充更新或不同的源码同步提交，在此说明。>适用于 <CPU 架构、macOS 版本及显卡范围>。 [上游发行版](<上游 tag 链接>) · [本版源码](<GeekAudio 发布提交链接>)

### 本次更新 · What has been added

- **<本次变化>。** <相对上一个公开正式版，用户会看到什么变化，在哪些条件下生效。> [修复提交](<链接>)

### 同步 HighDelay NVK <上游版本>

- **<上游变化>。** <本版实际纳入的上游修复或更新，以及必要的默认值或开关。> [上游提交或 PR](<链接>)

### GeekAudio 累计补丁

- **<功能>。** <当前仍随包交付的行为、适用设备和启用条件。> [来源](<链接>)

### 下载、安装与恢复

- `01-geekaudio-nullmoth-<版本>-full.tar.gz` 为完整驱动包。校验、解压后运行 `pkgroot/Install.command`，保存工作并重启。
- `wine-nvk-provider-<版本>-nvk.tar.gz` 供已有 Wine 或 CrossOver 的用户单独安装。<适用的设置指南。>
- `nvidia-arm-scripts-<版本>.tar.gz` 为可选 ARM 转译工具。<本版安装入口与指南。>
- 下载全部附件后运行 `shasum -a 256 -c SHA256SUMS`。<按最终归档说明固件来源、全新离线安装需要准备的文件与放置位置。>

保留上一份可启动的驱动包。<给出启动失败时的恢复入口，并链接本版恢复步骤。>

### 验证范围

<分别写出包校验、构建或内核集合链接、安装重启、实机测试的实际结果。写明 GPU、macOS、关键条件、指标与未验证范围。>

### English

**New in Revision <编号>.** <本次变化和生效条件。>

**Upstream sync.** <上游版本与本次纳入的主要变化。>

**Cumulative GeekAudio patches.** <当前保留的功能和关键开关。>

**Install and verify.** <完整包、可选附件、固件、校验与恢复。>

**Validation.** <与中文相同的实测条件、结论与限制。>

**完整包 SHA-256 / Full archive SHA-256**

`<最终完整包的 SHA-256，64 个小写十六进制字符>`
```

## 每版核对

- **变化归属。** 对照上一个公开正式版、本版 tag 的源码和实际入包内容。GeekAudio 新增或修改的行为放在“本次更新”，上游已接手的实现放在“同步 HighDelay NVK”。累计补丁可按显示、音频、视频及安装兼容分组，更新已经变化的开关、默认值和适用范围。写明本版 ANGLE 默认后端。
- **验证证据。** 旧版结果需标注版本。性能数据写明测试时长、统计口径和对照条件。例如，区分解码丢帧与显示队列丢弃，区分追踪开启时的采集与关闭时的整机 CPU。只有在最终包已验证无外部固件也能全新离线安装时，才写“单包可离线安装”。
- **附件与校验。** 按最终上传的文件名核对三个归档，确保同页 `SHA256SUMS` 为每个归档各列一条记录。正文末尾的哈希取自清单中的完整包条目。草稿中校对附件名、字节数与摘要。正式发布后从公开地址回下载四个附件，运行清单校验并回读正文，确认 tag、Latest 状态及中英文数据。
- **只改文案时。** 编辑已有 Release 的描述，回读公开页面，核对章节顺序、链接、文件名和哈希。格式修订复用原 tag 与已验证的附件。
