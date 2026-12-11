<a id="nullmoth-nvidia-driver-for-macos--nvk-fork"></a>
# NullMoth NVIDIA Driver for macOS — NVK fork

[English](README.md) · Tiếng Việt · [简体中文](README.zh-CN.md)

Driver Metal với các runtime Zink OpenGL và Vulkan gốc cho **Intel macOS Sequoia 15.5+
và Tahoe 26**, dùng GPU **NVIDIA Turing trở lên** (GTX 16, RTX 20–50,
Quadro RTX). Dựa trên [driver của NullMoth](https://github.com/nullmoth/nvidia-macos-driver).

**[Tải driver](https://github.com/HighDelay/nvidia-macos-driver-nvk/releases)** ·
[Card được hỗ trợ](docs/CARD-SUPPORT.md) · [Khắc phục sự cố](docs/TROUBLESHOOTING.md)

<a id="install--by-hand"></a>
## Cài đặt thủ công

1. Cấu hình [OpenCore](docs/OPENCORE-SETUP.md): các boot argument bắt buộc, SIP,
   SecureBootModel, Lilu/AMFIPass và cài đặt BIOS đều được liệt kê ở đó.
2. Tải gói driver của bản fork này và giải nén thư mục `pkgroot/`.
3. Chạy:

```sh
cd ~/Downloads/pkgroot
shasum -a 256 --strict -c SHA256SUMS --quiet
sudo ./install.sh
sudo shutdown -r now
```

Bạn cũng có thể nhấp đúp `Install.command` thay cho việc chạy `install.sh`.
Làm theo mọi hướng dẫn phê duyệt extension trong **Privacy & Security** và khởi động lại
khi được yêu cầu. Trình cài đặt sao lưu driver cũ và dựng lại
kernel collection. Đừng nạp thêm các kext này qua `EFI/OC/Kexts`.

`Verify.command` kiểm tra toàn bộ gói và chạy chẩn đoán GPU/CGL.
Xem [hướng dẫn về gói cài đặt](docs/COMBINED-INSTALL.md).

Trình cài đặt cung cấp tùy chọn thử nghiệm **hỗ trợ màn hình laptop Intel** (`NMIntelFB`),
mặc định là **No**, dành cho màn hình trong được nối với GPU Intel chưa được hỗ trợ. Các
lựa chọn đã bật trước đó được giữ lại khi cập nhật. Xem [khi nào nên bật](docs/INTEL-PANEL.md).

Trình cài đặt cũng cung cấp tùy chọn **thử nghiệm hỗ trợ màn hình AMD muxless**
(`NMGopFB`), mặc định là **No**, dành cho laptop có GPU AMD cấp framebuffer khi khởi động.
Chỉ chọn một tùy chọn màn hình. [Thiết lập màn hình AMD](docs/AMD-PANEL.md)

[Hỗ trợ TGP trên laptop](docs/NOTEBOOK-TGP.md) ở mức thử nghiệm có sẵn qua
`nvrmtgp=1`; mặc định tắt và dùng ngân sách công suất của firmware laptop.

[NMXAudio HD Audio](docs/OPTIONAL-AUDIO.md) tùy chọn được đề nghị riêng trên
Tahoe, cũng mặc định là **No**. Các driver âm thanh độc lập hiện có được giữ nguyên.

[Local AI](docs/LOCAL-AI.md) tùy chọn (Hackintosh-cuda của GeekAudio) mặc định là
**No** và chuẩn bị sẵn một trình hỗ trợ để tải và xác minh bản phát hành của GeekAudio sau khi khởi động lại.

<a id="1401-mac-app"></a>
## Ứng dụng 1401 Mac

Tải [ứng dụng 1401 Mac](https://github.com/nullmoth/1401/releases) gốc,
mở file ảnh đĩa và chạy **1401**, rồi làm theo trình cài đặt của nó. Ứng dụng tự động hóa việc cấu hình
OpenCore, cài driver và khôi phục qua menu khởi động. Hãy giữ ổ đĩa khởi động
OpenCore được cắm khi dùng ứng dụng. Các runtime Zink và game gốc của bản fork này
yêu cầu **gói của bản fork này**, cài theo cách ở trên.

Với các ứng dụng chỉ có bản ARM mà không dùng 1401, hãy dùng [bộ script ARM riêng](tools/arm-apps/README.md).
Chúng cài trình dịch độc lập và không động đến driver GPU/OpenCore.

<a id="uninstall--recovery"></a>
## Gỡ cài đặt / khôi phục

```sh
cd ~/Downloads/pkgroot
sudo ./uninstall.sh
sudo shutdown -r now
```

Nếu macOS không khởi động được, hãy làm theo [các bước gỡ khi khôi phục](docs/COMBINED-INSTALL.md#recovery-removal)
với `nullmoth-remove=1`, rồi cài lại gói trước đó đã hoạt động tốt.

<a id="minecraft-native-vulkan"></a>
## Minecraft dùng Vulkan gốc

[Aetherium — mod shader Vulkan tùy chọn](https://github.com/HighDelay/aetherium)

| Renderer | Đường đi của shader ứng dụng |
| --- | --- |
| Apple OpenGL | OpenGL → Apple GL-on-Metal → NVMTL → NVK → GPU |
| Zink OpenGL | OpenGL → Mesa/Zink → native NVK → GPU |
| Vulkan / MoltenVK | Vulkan → MoltenVK → Metal → NVMTL → NVK → GPU |
| Vulkan / NVK Bridge | Vulkan → native NVK → GPU |

Các đường đi gốc bỏ qua bước dịch shader của Metal. Việc hiển thị vẫn dùng các
bản sao GPU vào drawable của Metal và bộ ghép hình của macOS; chưa có số liệu FPS tăng nào được kiểm chứng.

<a id="native-opengl-with-zink"></a>
<a id="opengl-through-zink-tahoe-only"></a>
<a id="opengl-through-zink"></a>

### OpenGL qua Zink

Cài gói có Zink cho **Sequoia 15.5+ hoặc Tahoe**, rồi chạy
Minecraft với **OpenGL**. Không cần mod đi kèm, mod loader hay đối số JVM nào.
F3/log sẽ hiển thị **zink** và **NVK**; nút bật/tắt VSync của Minecraft hoạt động.

Lối chơi Minecraft đã được kiểm chứng trên Tahoe và Sequoia 15.8.1 / RTX 2070 SUPER
với BAR1 256 MiB, bao gồm cả việc sửa lỗi crash do BAR nhỏ và cửa sổ đen.
[Khả năng tương thích, bản dựng và kết quả kiểm thử](docs/ZINK-OPENGL.md).

<a id="official-vulkan-renderer-with-nvk-bridge"></a>
### Renderer Vulkan chính thức với NVK Bridge

Yêu cầu **Minecraft 26.3** và **Intel Java 25**. Minecraft gốc có thể chọn
provider gốc bằng một đối số JVM được lưu; không cần mod đi kèm.

1. Cài driver của bản fork này cùng runtime Minecraft của nó rồi khởi động lại.
2. Thêm dòng này vào cuối **JVM arguments** của launcher:

   ```text
   -Dorg.lwjgl.vulkan.libname=/Library/GPUBundles/nvmtl/minecraft/lib/libnvk_minecraft.dylib
   ```

3. Chọn **Vulkan**, khởi động lại Minecraft và kiểm tra F3 có **NVK Mesa**.

[Hướng dẫn cho Prism/Minecraft Launcher, di chuyển và khôi phục](nvk/native-macos/INSTALL.md).
Fabric/NeoForge là tùy chọn cho các mod khác. Cách chọn thư viện mặc định của Minecraft trên macOS
vẫn ưu tiên MoltenVK khi không có đối số này.

<a id="other-vulkan-applications"></a>
## Các ứng dụng Vulkan khác

MPV và các ứng dụng cho phép chọn provider Vulkan tùy chỉnh có thể dùng cùng bridge này.
Xem [hướng dẫn MPV và thư viện tùy chỉnh](nvk/native-macos/APPLICATIONS.md), bao gồm
bản cập nhật runtime tương thích loader bắt buộc sau `v2.7.1-nvk`.

<a id="wine--crossover-native-vulkan"></a>
## Wine / CrossOver dùng Vulkan gốc

Driver đi kèm NVK gốc, **DXVK cho D3D11**, **vkd3d-proton cho D3D12**,
hỗ trợ DLSS Super Resolution và FPS HUD. Cách này bỏ qua MoltenVK và bước dịch
shader của NVMTL; Wine và DXVK/vkd3d vẫn còn.

**[Bắt đầu với hướng dẫn thiết lập Wine / CrossOver đầy đủ](nvk/wine-macos/INSTALL.md)**
để có bản Wine tương thích, tạo prefix/bottle, cài DXVK và các lệnh
khởi chạy. D3D12/DLSS là các bước tùy chọn **sau** khi thiết lập xong. Provider nằm ở
`/Library/GPUBundles/nvmtl/wine`; bản thân Wine được cài riêng.

Để dùng độc lập, hãy tải **Wine Crossover 11.0-1 osx64** (bản
không ký) trực tiếp từ [các bản phát hành Wine của YAAGL](https://github.com/yaagl/anime-game-wine/releases).
Hướng dẫn thiết lập có phần giải nén và cấu hình prefix; việc lấy file Wine
không cần đến launcher YAAGL-NVK.

Với **ZZZ, Genshin Impact hoặc Honkai: Star Rail**, hãy dùng
[YAAGL NVK](https://github.com/HighDelay/yaagl-nvk/releases) và
[hướng dẫn thiết lập](https://github.com/HighDelay/yaagl-nvk/blob/main/docs/NVK.md) của nó.
Nó tải Wine và dùng runtime đồ họa đã cài của driver này.
Đã kiểm chứng: chơi ZZZ/HSR Global, hiển thị trong game của GI và ZZZ D3D12/DLSS SR.
Với GI, hãy bật **Steam Patch** và **Timeout fix**. CrossOver thương mại, DLSSG
và ray tracing vẫn chưa được kiểm chứng.

<a id="obs-display-capture"></a>
## Ghi hình màn hình bằng OBS

Tương thích OBS được **tự động bật chỉ cho OBS**: renderer OpenGL của Apple
cùng **ghi hình SDR BGRA 8-bit**. Các ứng dụng khác tiếp tục dùng Zink.
Hãy chọn màn hình của bạn trong **macOS Screen Capture**.
[Chi tiết và cách tắt](docs/ZINK-OPENGL.md#obs-display-capture-compatibility).

<a id="control-panel-nvcontrol"></a>
## Bảng điều khiển: NVControl

Để kiểm soát driver tốt hơn, hãy dùng [NVControl](https://github.com/xnpty/NVControl)
của xnpty: bảng điều khiển macOS gốc kèm trình giám sát GPU trên thanh menu cho driver này.
Nó hiển thị nhiệt độ, công suất, xung nhịp và tải theo thời gian thực, đổi độ phân giải và tần số
quét, đồng thời chỉnh các cài đặt của driver trong khối riêng của bạn ở `nvrm610.conf` và
boot-args, có sao lưu và hoàn tác trước mỗi thay đổi. Tải về từ
[trang phát hành](https://github.com/xnpty/NVControl/releases/latest). NVControl là
một ứng dụng riêng và không thuộc gói driver.

Phiên bản **tiếng Trung giản thể** của GeekAudio, có thêm bài benchmark RTX, có tại
[GeekAudio/NVControl](https://github.com/GeekAudio/NVControl)
([trang phát hành](https://github.com/GeekAudio/NVControl/releases/latest)).

<a id="activity-monitor-gpu-usage"></a>
## Mức dùng GPU trong Activity Monitor

**GPU %** và **GPU Time** theo từng tiến trình cho ứng dụng Metal là tùy chọn và
**mặc định tắt**. [Bật hoặc tắt việc thống kê](docs/GPU-UTILIZATION.md#per-process-metal-accounting-experimental).

<a id="additional-video-codecs"></a>
## Codec video bổ sung

Addon codec bổ sung **giải mã phần cứng VP8/VP9 trên RTX 20**, đồng thời giữ
các bộ mã hóa H.264/HEVC hiện có. VP9 hỗ trợ đầu ra VideoToolbox 8-bit và 10-bit.
Mã hóa VP8/VP9 dùng phần mềm; Turing không có phần cứng AV1.
Các đường codec Ada/Ampere hiện có được giữ nguyên.
[Thiết lập, giới hạn theo ứng dụng và bản dựng](video/INSTALL.md).

<a id="build-from-source"></a>
## Dựng từ mã nguồn

Yêu cầu Xcode command line tools, Rust (stable), Meson/Ninja và
`open-gpu-kernel-modules` của NVIDIA phiên bản **620.70.06** cho các thành phần kernel. NVK dùng
header **610.57.04** cùng bản vá tương thích NVOS đã ghi lại.

```sh
build/build_xlate.sh
RELEASE=1 build/build_plugin.sh
build/build_nvk.sh /path/to/mesa-git /path/to/ogkm-610.57.04 /path/to/nvk-output
build/accel_build.sh <src> <out>
build/accel_build_all.sh kexts/NVRM <out>
```

Các lệnh này dựng trình dịch, plugin Metal, NVK, các kext và cả hai accelerator cho hai phiên bản hệ điều hành.
Trình dựng NVK xuất Mesa **26.3.1** chính thức từ `nvk/MESA_BASE` và áp dụng
toàn bộ chuỗi bản vá tương thích 620, bao gồm các công cụ biên dịch gốc khớp phiên bản.
[Đầu vào dựng Mesa và việc kiểm chứng](docs/NVK-BASE-AND-HEADERS.md).
Hãy dựng lại **cả hai accelerator** mỗi khi `nvrm_vram_abi.h` hoặc `nvrm_gpuva_abi.h`
thay đổi. [Hướng dẫn dựng và đóng gói Zink](docs/ZINK-OPENGL.md#building-locally).

[Kiến trúc](docs/HOW-IT-WORKS.md) · [Xoay màn hình](docs/DISPLAY-ROTATION.md) ·
[Đóng góp](CONTRIBUTING.md) · [Ủng hộ upstream](https://buymeacoffee.com/nullmoth)

Mã driver: [PolyForm Noncommercial](LICENSE); trình dịch: [LGPL-3.0](translator/LICENSE);
Mesa/NVK/Zink: MIT; firmware mang giấy phép của NVIDIA. Xem [NOTICE](NOTICE).
