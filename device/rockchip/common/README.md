# Baicai Rockchip Linux SDK

面向 Baicai 系列 Rockchip SoC 开发板的 Linux SDK，集成 U-Boot 2025.04、Linux 6.12（`6.12.69`）内核、开源 Mesa GPU 驱动栈（Panfrost / Panthor）以及 Ubuntu 26.04.1 LTS（Resolute）arm64 根文件系统。

## 特性概览

- **Bootloader**：U-Boot 2025.04（`u-boot/`）+ Rockchip 预置二进制固件（`rkbin/`）
- **Linux 内核**：Linux 6.12.69（`kernel-6.12/`），采用 `extboot` 镜像格式与 `parameter-extboot.txt` 分区表
- **根文件系统**：Ubuntu 26.04.1 LTS（Resolute，`ubuntu26.04/`），提供两个版本：
  - `kde`：KDE Plasma 6 Wayland 桌面版（SDDM Wayland 登录器 + 上游 `plasma-keyboard` 虚拟触摸键盘）
  - `lite`：无桌面控制台版
- **GPU 与多媒体**：
  - GPU 用户态统一使用开源 Mesa（OpenGL / GLES / Vulkan），搭配内核 Panfrost 或 Panthor，不再安装闭源 `libmali`
  - Rockchip 多媒体 / ISP / NPU 用户态包（RGA2、MPP、`gst-rkmpp`、`rkaiq`/`rkisp`、`rknpu2`、`rktoolkit`）由 `ubuntu26.04/packages/arm64/` 本地安装

## 支持芯片与配置

每个芯片目录同时包含指向对应 `*_ubuntu_kde_defconfig` 的默认 `rockchip_defconfig` 软链接。

| SoC | 芯片目录 (`chip`) | KDE 桌面版配置 | Lite 控制台版配置 | 设备树 (DTS) | 内核 GPU 驱动 |
|-----|-------------------|----------------|-------------------|--------------|---------------|
| RK3562 | `rk3562` | `Baicai_rk3562_ubuntu_kde_defconfig` | `Baicai_rk3562_ubuntu_lite_defconfig` | `rk3562-baicai` | Panfrost |
| RK3566 | `rk3566_rk3568` | `Baicai_rk3566_ubuntu_kde_defconfig` | `Baicai_rk3566_ubuntu_lite_defconfig` | `rk3566-baicai` | Panfrost |
| RK3568 | `rk3566_rk3568` | `Baicai_rk3568_ubuntu_kde_defconfig` | `Baicai_rk3568_ubuntu_lite_defconfig` | `rk3568-baicai` | Panfrost |
| RK3572 | `rk3572` | `Baicai_rk3572_ubuntu_kde_defconfig` | `Baicai_rk3572_ubuntu_lite_defconfig` | `rk3572-baicai` | Panthor |
| RK3576 | `rk3576` | `Baicai_rk3576_ubuntu_kde_defconfig` | `Baicai_rk3576_ubuntu_lite_defconfig` | `rk3576-baicai` | Panfrost |
| RK3588 | `rk3588` | `Baicai_rk3588_ubuntu_kde_defconfig` | `Baicai_rk3588_ubuntu_lite_defconfig` | `rk3588-baicai` | Panthor |

## 目录结构

```text
.
├── build.sh -> device/rockchip/common/scripts/build.sh    # SDK 统一构建脚本
├── Makefile -> device/rockchip/common/Makefile            # Make 封装入口
├── rkflash.sh -> device/rockchip/common/scripts/rkflash.sh # Linux 烧录脚本
├── device/rockchip/                                       # 芯片配置、分区表与构建脚本
├── u-boot/                                                # U-Boot 2025.04 源码
├── rkbin/                                                 # Rockchip DDR / Miniloader / ATF 固件
├── kernel -> kernel-6.12                                  # Linux 6.12.69 内核源码与板级 DTS
├── baicai-bin/                                            # U-Boot uImage 格式 initrd 及重建脚本
├── ubuntu26.04/                                           # Ubuntu 26.04 Resolute rootfs 构建目录
├── prebuilts/                                             # 预置 aarch64 交叉编译工具链
└── tools/                                                 # Linux / Windows / macOS 打包与烧录工具
```

## 构建环境要求

- 推荐使用 Ubuntu x86_64 主机，且 SDK 源码必须位于 Linux 原生文件系统（`ext4` / `f2fs` / `btrfs` / `xfs`）分区下。
- 构建宿主需安装 `sudo`、`python3`、`rsync`、`gcc`、`g++`、`bc`、`bison`、`flex`、`libssl-dev`、`device-tree-compiler`、`u-boot-tools`、`qemu-user-static`、`binfmt-support`、`wget`、`tar`、`e2fsprogs`、`p7zip-full` 等基础依赖。

## 快速开始

### 1. 选择芯片与 defconfig

首次构建或切换目标 SoC 时，使用 `<chip>:<defconfig>` 指定芯片目录与配置文件，或运行 `./build.sh chip` 交互选择：

```bash
# 示例：选择 RK3572 Ubuntu 26.04 KDE Wayland 配置
./build.sh rk3572:Baicai_rk3572_ubuntu_kde_defconfig

# 或交互式选择芯片与 defconfig
./build.sh chip
```

### 2. 完整编译

```bash
./build.sh all
```

编译日志保存在 `output/log/`，生成的固件位于 `output/firmware/`（`rockdev/` 软链接指向此目录），完整升级包为 `output/firmware/update.img`。

### 3. 按模块单独编译

```bash
./build.sh help        # 查看所有可用构建目标
./build.sh uboot       # 仅编译 U-Boot 与 Loader
./build.sh kernel      # 仅编译内核与设备树
./build.sh extboot     # 仅打包 extboot 启动镜像 (boot.img)
./build.sh ubuntu      # 仅构建 Ubuntu 26.04 rootfs 镜像
./build.sh firmware    # 检查并打包分区固件
./build.sh updateimg   # 打包 update.img 完整固件
./build.sh all-release # 完整编译并归档至 output-release/
```

> 更多 Ubuntu 26.04 rootfs 构建细节、包清单及缓存清理说明请参见 [ubuntu26.04/readme.md](../../../ubuntu26.04/readme.md)。修改 `ubuntu26.04/` 中的包集、overlay 或品牌配置后，需先删除旧的 `.img`（必要时连同 `ubuntu-base-resolute-*.tar.gz`）再重新执行 `./build.sh ubuntu`。

### 4. 重建 initrd（可选）

当内核版本、内置模块元数据、Panthor/蓝牙固件或 `e2fsprogs` 更新后，可在编译内核后执行：

```bash
./baicai-bin/scripts/mk-initrd.sh
```

脚本会刷新 `modules.builtin`、`arm/mali` 与 `rtl_bt` 固件以及来自 Resolute rootfs 的 `e2fsck`（支持 ext4 `orphan_file` / `FEATURE_C12`），并重新生成 `baicai-bin/initrd/arm64/initrd-6.12.69`。

## 固件烧录

设备进入 Loader / Maskrom 模式后，可使用以下方式烧录：

- **Linux 主机**：通过 `./rkflash.sh`（调用 `tools/linux/Linux_Upgrade_Tool`）：
  ```bash
  ./rkflash.sh update   # 烧录完整镜像 output/firmware/update.img
  ./rkflash.sh boot     # 单独烧录 boot.img
  ./rkflash.sh uboot    # 单独烧录 uboot.img
  ./rkflash.sh rootfs   # 单独烧录 rootfs.img
  ```
- **Windows / macOS 主机**：使用 `tools/windows/RKDevTool` 或 `tools/mac/upgrade_tool` 烧录 `output/firmware/update.img`。

## 默认系统信息

- **操作系统**：Ubuntu 26.04.1 LTS (Resolute) arm64
- **主机名**：`baicai`
- **默认账户**：
  - 普通用户：`cat` / 密码：`temppwd`（位于 `sudo`/`video`/`audio`/`render` 组，默认免密 `sudo`）
  - 管理员：`root` / 密码：`root`
- **默认 APT 源**：`https://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports/`（配置文件：`ubuntu26.04/ubuntu.sources`）
