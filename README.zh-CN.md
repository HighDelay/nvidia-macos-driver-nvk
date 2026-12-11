<a id="nullmoth-nvidia-driver-for-macos--nvk-fork"></a>
# NullMoth NVIDIA Driver for macOS — NVK fork

[English](README.md) · [Tiếng Việt](README.vi.md) · 简体中文

带有原生 Zink OpenGL 和 Vulkan 运行时的 Metal 驱动，适用于 **Intel macOS Sequoia 15.5+
和 Tahoe 26**，支持 **NVIDIA Turing 及更新架构** 的 GPU（GTX 16、RTX 20–50、
Quadro RTX）。基于 [NullMoth 的驱动](https://github.com/nullmoth/nvidia-macos-driver)。

**[驱动下载](https://github.com/HighDelay/nvidia-macos-driver-nvk/releases)** ·
[显卡支持](docs/CARD-SUPPORT.md) · [故障排除](docs/TROUBLESHOOTING.md)

<a id="install--by-hand"></a>
## 手动安装

1. 配置 [OpenCore](docs/OPENCORE-SETUP.md)：必需的启动参数、SIP、
   SecureBootModel、Lilu/AMFIPass 和 BIOS 设置都列在该文档中。
2. 下载本分支的驱动压缩包，并解压出其中的 `pkgroot/` 文件夹。
3. 运行：

```sh
cd ~/Downloads/pkgroot
shasum -a 256 --strict -c SHA256SUMS --quiet
sudo ./install.sh
sudo shutdown -r now
```

也可以双击 `Install.command` 来代替运行 `install.sh`。
请按照 **Privacy & Security** 中的扩展批准提示操作，并在需要时重启。
安装程序会备份旧驱动并重建内核集合（kernel collection）。
请勿再通过 `EFI/OC/Kexts` 注入这些 kext。

`Verify.command` 会检查完整的安装包并运行 GPU/CGL 诊断。
参见[安装包指南](docs/COMBINED-INSTALL.md)。

安装程序提供实验性的 **Intel 笔记本屏幕支持**（`NMIntelFB`），
默认选择 **No**，适用于内置屏幕连接在不受支持的 Intel GPU 上的情况。
已有的启用选择会在更新后保留。参见[何时启用](docs/INTEL-PANEL.md)。

安装程序还提供**实验性的 AMD muxless 屏幕支持**
（`NMGopFB`），默认选择 **No**，适用于由 AMD GPU 提供启动帧缓冲的笔记本。
屏幕选项只能选择其一。[AMD 屏幕设置](docs/AMD-PANEL.md)

实验性的[笔记本 TGP 支持](docs/NOTEBOOK-TGP.md)可通过
`nvrmtgp=1` 启用；默认关闭，并使用笔记本固件的功耗预算。

可选的 [NMXAudio HD Audio](docs/OPTIONAL-AUDIO.md) 在
Tahoe 上单独提供，同样默认选择 **No**。已有的独立音频驱动会被保留。

可选的 [Local AI](docs/LOCAL-AI.md)（GeekAudio 的 Hackintosh-cuda）默认选择
**No**，并会预置一个辅助程序，在重启后下载并校验 GeekAudio 的发布版本。

<a id="1401-mac-app"></a>
## 1401 Mac 应用

下载上游的 [1401 Mac 应用](https://github.com/nullmoth/1401/releases)，
打开其磁盘映像并运行 **1401**，然后按照其安装程序操作。它会自动完成 OpenCore
配置、驱动安装和启动菜单恢复。使用期间请保持 OpenCore
启动盘处于连接状态。本分支的 Zink 和原生游戏运行时
需要**本分支的安装包**，并按上述方法安装。

对于不使用 1401 的仅限 ARM 的应用，请使用[单独的 ARM 脚本](tools/arm-apps/README.md)。
它们会安装独立的转译器，不会改动 GPU 驱动或 OpenCore。

<a id="uninstall--recovery"></a>
## 卸载 / 恢复

```sh
cd ~/Downloads/pkgroot
sudo ./uninstall.sh
sudo shutdown -r now
```

如果 macOS 无法启动，请使用 `nullmoth-remove=1`，按照[恢复移除步骤](docs/COMBINED-INSTALL.md#recovery-removal)操作，
然后重新安装之前可正常工作的安装包。

<a id="minecraft-native-vulkan"></a>
## Minecraft 原生 Vulkan

[Aetherium — 可选的 Vulkan 光影 mod](https://github.com/HighDelay/aetherium)

| 渲染器 | 应用着色器路径 |
| --- | --- |
| Apple OpenGL | OpenGL → Apple GL-on-Metal → NVMTL → NVK → GPU |
| Zink OpenGL | OpenGL → Mesa/Zink → native NVK → GPU |
| Vulkan / MoltenVK | Vulkan → MoltenVK → Metal → NVMTL → NVK → GPU |
| Vulkan / NVK Bridge | Vulkan → native NVK → GPU |

原生路径绕过了 Metal 着色器转译。画面呈现仍然使用 GPU
拷贝到 Metal drawable 以及 macOS 合成；不声称有经过对照测试的 FPS 提升。

<a id="native-opengl-with-zink"></a>
<a id="opengl-through-zink-tahoe-only"></a>
<a id="opengl-through-zink"></a>

### 通过 Zink 使用 OpenGL

为 **Sequoia 15.5+ 或 Tahoe** 安装带 Zink 的安装包，然后以 **OpenGL** 启动
Minecraft。无需配套 mod、mod 加载器或 JVM 参数。
F3/日志应显示 **zink** 和 **NVK**；Minecraft 的 VSync 开关可正常使用。

Minecraft 游戏过程已在 Tahoe 和 Sequoia 15.8.1 / RTX 2070 SUPER
（256 MiB BAR1）上验证，包括小 BAR 崩溃和黑窗口问题的修复。
[兼容性、构建和测试结果](docs/ZINK-OPENGL.md)。

<a id="official-vulkan-renderer-with-nvk-bridge"></a>
### 使用 NVK Bridge 的官方 Vulkan 渲染器

需要 **Minecraft 26.3** 和 **Intel Java 25**。原版 Minecraft 只需保存一个 JVM 参数，
即可选择原生提供程序；无需配套 mod。

1. 安装本分支的驱动及其 Minecraft 运行时，然后重启。
2. 将以下内容追加到启动器的 **JVM arguments**：

   ```text
   -Dorg.lwjgl.vulkan.libname=/Library/GPUBundles/nvmtl/minecraft/lib/libnvk_minecraft.dylib
   ```

3. 选择 **Vulkan**，重启 Minecraft，并在 F3 中确认显示 **NVK Mesa**。

[Prism/Minecraft Launcher 说明、迁移与回滚](nvk/native-macos/INSTALL.md)。
Fabric/NeoForge 对其他 mod 是可选的。若没有该参数，Minecraft 在 macOS 上的默认库
选择仍会优先使用 MoltenVK。

<a id="other-vulkan-applications"></a>
## 其他 Vulkan 应用

MPV 以及支持自定义 Vulkan 提供程序的应用可以使用同一个 bridge。
参见 [MPV 与自定义库指南](nvk/native-macos/APPLICATIONS.md)，其中包括
`v2.7.1-nvk` 之后所需的与加载器兼容的运行时更新。

<a id="wine--crossover-native-vulkan"></a>
## Wine / CrossOver 原生 Vulkan

驱动捆绑了原生 NVK、**用于 D3D11 的 DXVK**、**用于 D3D12 的 vkd3d-proton**、
DLSS Super Resolution 支持和 FPS HUD。这样绕过了 MoltenVK 和 NVMTL 的
着色器转译；Wine 和 DXVK/vkd3d 仍然存在。

**[请从完整的 Wine / CrossOver 设置指南开始](nvk/wine-macos/INSTALL.md)**，
了解兼容的 Wine 构建、prefix/bottle 创建、DXVK 安装和启动
命令。D3D12/DLSS 是该设置**之后**的可选步骤。提供程序位于
`/Library/GPUBundles/nvmtl/wine`；Wine 本身需单独安装。

如需独立使用，请直接从 [YAAGL 的 Wine 发布页](https://github.com/yaagl/anime-game-wine/releases)
下载 **Wine Crossover 11.0-1 osx64**（未签名
压缩包）。设置指南涵盖解压和 prefix 设置；获取 Wine 二进制文件
并不需要 YAAGL-NVK 启动器。

对于 **ZZZ、Genshin Impact 或 Honkai: Star Rail**，请使用
[YAAGL NVK](https://github.com/HighDelay/yaagl-nvk/releases) 及其
[设置指南](https://github.com/HighDelay/yaagl-nvk/blob/main/docs/NVK.md)。
它会下载 Wine，并使用本驱动已安装的图形运行时。
已验证：ZZZ/HSR 国际服游戏过程、GI 游戏内渲染以及 ZZZ D3D12/DLSS SR。
对于 GI，请启用 **Steam Patch** 和 **Timeout fix**。商业版 CrossOver、DLSSG
和光线追踪仍未验证。

<a id="obs-display-capture"></a>
## OBS 显示器捕获

OBS 兼容性**仅对 OBS 自动启用**：使用 Apple 的 OpenGL
渲染器以及 **8 位 BGRA SDR 捕获**。其他应用继续使用 Zink。
请在 **macOS Screen Capture** 中选择你的显示器。
[详情与关闭方法](docs/ZINK-OPENGL.md#obs-display-capture-compatibility)。

<a id="control-panel-nvcontrol"></a>
## 控制面板：NVControl

如需对驱动进行更多控制，请使用 xnpty 开发的 [NVControl](https://github.com/xnpty/NVControl)：
一款面向本驱动的原生 macOS 控制面板和菜单栏 GPU 监视器。
它可实时显示温度、功耗、频率和负载，切换分辨率和刷新
率，并在 `nvrm610.conf` 和 boot-args 中你自己的配置块里编辑驱动设置，
每次更改前都会备份并支持回滚。可从其
[发布页](https://github.com/xnpty/NVControl/releases/latest)下载。NVControl 是
独立的应用，不属于驱动安装包。

GeekAudio 提供了 **简体中文版** [GeekAudio/NVControl](https://github.com/GeekAudio/NVControl)，
并额外加入了 RTX 基准测试。可从其
[发布页](https://github.com/GeekAudio/NVControl/releases/latest)下载。

<a id="activity-monitor-gpu-usage"></a>
## Activity Monitor 中的 GPU 占用

Metal 应用的按进程 **GPU %** 和 **GPU Time** 为可选功能，
**默认关闭**。[启用或停用统计](docs/GPU-UTILIZATION.md#per-process-metal-accounting-experimental)。

<a id="additional-video-codecs"></a>
## 附加视频编解码器

编解码器附加组件为 **RTX 20 增加 VP8/VP9 硬件解码**，并保留
现有的 H.264/HEVC 编码器。VP9 支持 8 位和 10 位 VideoToolbox 输出。
VP8/VP9 编码使用软件实现；Turing 没有 AV1 硬件支持。
现有的 Ada/Ampere 编解码路径保持不变。
[设置、应用限制和构建](video/INSTALL.md)。

<a id="build-from-source"></a>
## 从源码构建

需要 Xcode 命令行工具、Rust（stable）、Meson/Ninja，以及用于内核组件的 NVIDIA
`open-gpu-kernel-modules` **620.70.06**。NVK 使用
**610.57.04** 头文件以及已记录的 NVOS 兼容补丁。

```sh
build/build_xlate.sh
RELEASE=1 build/build_plugin.sh
build/build_nvk.sh /path/to/mesa-git /path/to/ogkm-610.57.04 /path/to/nvk-output
build/accel_build.sh <src> <out>
build/accel_build_all.sh kexts/NVRM <out>
```

这些命令会构建转译器、Metal 插件、NVK、kext 以及两个系统版本的加速器。
NVK 构建脚本会从 `nvk/MESA_BASE` 导出官方 Mesa **26.3.1**，并应用
完整的 620 兼容补丁链，包括与之匹配的原生编译器工具。
[Mesa 构建输入与验证](docs/NVK-BASE-AND-HEADERS.md)。
每当 `nvrm_vram_abi.h` 或 `nvrm_gpuva_abi.h` 发生变化时，
都要重新构建**两个加速器**。[Zink 构建与打包说明](docs/ZINK-OPENGL.md#building-locally)。

[架构](docs/HOW-IT-WORKS.md) · [显示旋转](docs/DISPLAY-ROTATION.md) ·
[参与贡献](CONTRIBUTING.md) · [支持上游](https://buymeacoffee.com/nullmoth)

驱动代码：[PolyForm Noncommercial](LICENSE)；转译器：[LGPL-3.0](translator/LICENSE)；
Mesa/NVK/Zink：MIT；固件遵循 NVIDIA 的许可。参见 [NOTICE](NOTICE)。
