# Ubuntu 26.04 Resolute 根文件系统（Baicai）

本 SDK 的桌面构建统一使用 Ubuntu Base 26.04.1、Resolute APT 源和 KDE Plasma 6 Wayland。GNOME、XFCE、Debian 及 Ubuntu 24.04 rootfs 构建入口均已移除；Ubuntu lite 作为无桌面的控制台版本继续保留。

每个 SoC 仅保留一个 Baicai 版型：RK3562 / RK3566 / RK3568 / RK3572 / RK3576 / RK3588。GPU 用户态为 Mesa（内核 Panfrost 或 Panthor），不再安装闭源 libmali。Rockchip 多媒体用户态（RGA、MPP、gst-rkmpp、rkaiq/rkisp）由 `packages/arm64/` 本地 deb 安装。

Ubuntu 仓库由本目录的 DEB822 模板 `ubuntu.sources` 配置，默认地址为 `https://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports/`。

## 构建

主机需要 sudo、qemu-user-static、binfmt-support、wget、tar、e2fsprogs 及 SDK 构建依赖。

```sh
./build.sh rk3572:Baicai_rk3572_ubuntu_kde_defconfig
./build.sh ubuntu
```

可用的 KDE / lite 配置：

```text
Baicai_rk3562_ubuntu_{kde,lite}_defconfig
Baicai_rk3566_ubuntu_{kde,lite}_defconfig
Baicai_rk3568_ubuntu_{kde,lite}_defconfig
Baicai_rk3572_ubuntu_{kde,lite}_defconfig
Baicai_rk3576_ubuntu_{kde,lite}_defconfig
Baicai_rk3588_ubuntu_{kde,lite}_defconfig
```

也可在本目录手工构建：

```sh
TARGET=kde ARCH=arm64 ./mk-base-ubuntu.sh
SOC=rk3572 TARGET=kde ARCH=arm64 ./mk-ubuntu-rootfs.sh
```

基础缓存为 `ubuntu-base-resolute-<target>-<arch>-<date>.tar.gz`，工作目录为 `binary-resolute/`，镜像为 `ubuntu-resolute-<soc>-<target>-rootfs.img`。修改品牌、GPU 或包集后需删除旧 img / base tar 再重建。

构建时 `prepare-rktoolkit.sh` 会将本地 rktoolkit 包重打包到工作目录，版本追加 `+baicai1`，移除与 `libdrm-tests` 冲突的 `/usr/bin/modetest`。

### KDE

- `TARGET=kde` 使用 `kde-full` 与 Plasma 6 Wayland 会话（`plasma-session-wayland`）；包清单在 `overlay/usr/local/share/baicai/kde-packages.list`。
- GPU：Resolute Mesa；KWin 使用 OpenGL 合成（`configure-kde-wayland`），chroot 后重新覆盖 `overlay-firmware/` 以确保 Panthor CSF 固件不被 `linux-firmware` 覆盖。
- 虚拟触摸键盘：直接使用上游 `plasma-keyboard`，通过 `configure-kde-wayland` 将 `/usr/share/applications/org.kde.plasma.keyboard.desktop` 设为 KWin Wayland 默认虚拟键盘并默认启用。

### SoC 相机引擎

| SoC | 包 |
|-----|-----|
| rk3562 | camera_engine_rkaiq_rk3562 |
| rk3566/3568 | camera_engine_rkaiq_rk3568 |
| rk3572 | camera_engine_rkaiq_rk3572 |
| rk3576 | camera_engine_rkaiq_rk3576 |
| rk3588 | camera_engine_rkaiq_rk3588 |
