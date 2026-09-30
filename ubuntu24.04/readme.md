# Ubuntu 24.04 Noble 根文件系统

本 SDK 的桌面构建统一使用 Ubuntu Base 24.04.5、Noble APT 源和 KDE Plasma Wayland。GNOME、XFCE 及 Debian rootfs 构建入口均已移除；Ubuntu lite 作为无桌面的控制台版本继续保留。

Ubuntu 仓库统一由本目录的 DEB822 模板 `ubuntu.sources` 配置，默认地址为 `https://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports/`，包含 noble、noble-updates、noble-backports 和 noble-security。两个构建阶段均将其安装到 `/etc/apt/sources.list.d/ubuntu.sources` 并移除旧 `/etc/apt/sources.list`，避免重复配置；第三方源文件保留。新基础包首次访问 HTTPS 使用构建主机 CA 证书，随后安装目标系统的 ca-certificates。

2026-09-14，RK3562 实板完成剩余 499 个包升级、旧包清理与重启。用户确认桌面、壁纸、红绿蓝、桌面/锁屏键盘及中文拼音上屏正常。运行内核保持已修复的 #117；本次不更新内核包。

## 构建

主机需要 sudo、qemu-user-static、binfmt-support、wget、tar、e2fsprogs 及 SDK 构建依赖。

```sh
./build.sh LubanCat_rk3562_ubuntu_kde_defconfig
./build.sh ubuntu
```

可用的 KDE 桌面配置为：

```text
LubanCat_rk3562_ubuntu_kde_defconfig
LubanCat_rk3566_ubuntu_kde_defconfig
LubanCat_rk3568_ubuntu_kde_defconfig
LubanCat_rk3576_ubuntu_kde_defconfig
LubanCat_rk3588_ubuntu_kde_defconfig
```

已有包含 DRM 修复的内核产物可继续使用。需要另行构建内核时再运行 `./build.sh kernel`。

也可在本目录手工构建：

```sh
TARGET=kde ARCH=arm64 ./mk-base-ubuntu.sh
SOC=rk3562 TARGET=kde ARCH=arm64 ./mk-ubuntu-rootfs.sh
```

基础缓存为 `ubuntu-base-noble-<target>-<arch>-<date>.tar.gz`，工作目录为 `binary-noble/`，镜像为 `ubuntu-noble-<soc>-<target>-rootfs.img`。不读取无 noble 标识的旧缓存。RK3562 KDE 已通过实板验收，其他处理器仍需分别验证。

构建时 `prepare-rktoolkit.sh` 会将本地 rktoolkit 包重打包到工作目录，版本追加 `+lubancat1`，移除与 `libdrm-tests` 冲突的 `/usr/bin/modetest` 并重新生成校验信息。其余工具保留，原始 deb 不变；modetest 由 Noble 的 `libdrm-tests` 提供。

### 完整 KDE 安装与旧缓存补齐

`TARGET=kde` 使用 `kde-full` 和 `--install-recommends`，包含 KDE 标准应用、管理工具、图形、多媒体、网络、个人信息管理、教育、游戏及推荐组件。包清单统一维护在 `overlay/usr/local/share/lubancat/kde-packages.list`，由 `overlay/usr/local/sbin/install-kde-desktop` 安装。系统设置、显示设置、锁屏/登录设置、网络、蓝牙、音量、电源、打印、Discover 软件中心及常用应用另行显式列出，确保旧的最小基础包也能补齐这些组件。

`mk-base-ubuntu.sh` 和 `mk-ubuntu-rootfs.sh` 都调用同一安装脚本；已有基础 tar 包可以继续复用。根文件系统阶段会补装缺少的包，并在生成镜像前通过 `install-kde-desktop --check` 检查整份清单。KDE 启用 BlueZ 服务，使用 PulseAudio 和蓝牙音频模块；安装时排除 `pipewire-pulse`，保留用于屏幕共享的 PipeWire/WirePlumber。

如果已有旧的根文件系统 img，SDK 会直接复用它；需要先备份旧 img 再重建。例如从 SDK 根目录执行：

```sh
mv -i ubuntu24.04/ubuntu-noble-rk3562-kde-rootfs.img \
    ubuntu24.04/ubuntu-noble-rk3562-kde-rootfs.img.minimal.bak
./build.sh rootfs
```

2026-09-15 的 Noble ARM64 依赖模拟中，现有最小镜像缺少清单里的 44 个包；补齐完整 KDE 共新增 1088 个包，无包移除。包元数据估算新增安装占用约 2.87 GiB、下载约 1.14 GiB。RK3562 KDE/Wayland、Mali 合成和屏幕键盘修复已经过实板验证，其他 SoC 仍需分别验收。依赖记录见 `../diagnostics/kde-full-20260915/README.md`。

## KDE Wayland

- SDDM 和 cat 自动登录会话均使用 Wayland。KWin 强制 DRM 后端与 Mali EGL 合成，不在全局 profile 中设置 DISPLAY。
- 所有 SoC 只安装 `packages/arm64/libmali/` 中对应的纯 `wayland-gbm` 驱动包；构建会要求每个 SoC 恰好匹配一个非 dbgsym 包，不再保留或选择 X11 版 libmali。
- KDE 镜像安装 `packages/arm64/chromium/` 中的 Ozone Wayland Chromium，并在构建阶段执行 `chromium --version` 验证动态库可加载。Chromium 所需的 `libjpeg.so.62` 由同目录的 `libjpeg62-turbo` 兼容包提供。
- RK3572 使用 `libmali-valhall-g310-g29p1-wayland-gbm` 和 `camera_engine_rkaiq_rk3572`。
- 内核须关闭 `CONFIG_DRM_IGNORE_IOTCL_PERMIT`；SDK 已有包含该修复的内核产物，本次未改内核源码或包。
- 从 Noble 仓库安装系统图形库；本地只注入需要的 Rockchip/Mali 包。SDDM 的发行版依赖仍会安装部分 Xorg 包，Xwayland 也用于兼容应用，但不启用 X11 桌面会话。
- 默认简体中文 locale/翻译及 Noto CJK 字体；在首次安装包前保留简体中文 `.mo` 文件。
- Maliit 和 Plasma 使用 Mali OpenGL ES 硬件绘制，`QSG_RENDER_LOOP=basic` 避开驱动在线程渲染路径的 EGL 崩溃；清除 `QT_QUICK_BACKEND`，不再强制软件绘制。提供英文、简体中文拼音和 emoji，桌面及锁屏支持显示/收起按钮，保留独立“键盘”按钮和 10 分钟息屏。
- Wayland 会话将 Qt/GTK 文本客户端固定使用原生 Wayland（`QT_QPA_PLATFORM=wayland`、`GDK_BACKEND=wayland`），确保 KWin 的 text-input 协议可用，中文拼音候选能提交到文本框；避免回落到 XWayland 导致只能输入拼音字母。
- 必须 `unset QT_IM_MODULE GTK_IM_MODULE XMODIFIERS`，不能设为空字符串：板上 Qt 5 的空 `QT_IM_MODULE` 会选择 compose，绕过 Wayland 中文提交。配置同时写入 `/etc/skel` 和默认 cat 用户，完整生效需重新登录。
- KDE rootfs 在所有 APT 升级之后安装 `packages/arm64/maliit/` 的 `2.3.1-5build2+lubancat2`，校验 SHA256 和最终安装版本，之后再应用 QML 按钮补丁。修复短候选列表越界、快速输入重复处理过期拼音、候选列表泄漏和编辑距离缓冲区少分配，并关闭拼音的退格词恢复逻辑，避免 Konsole 中已提交中文重新回到候选栏、无法正常删除。源码、补丁、回归测试与重建方法见 [keyboard-fixes/README.md](keyboard-fixes/README.md)。未对该包设置 hold；以后发行版升级覆盖本地版本时需重新评估并构建补丁。
- `lubancat-maliit-hide-button.py` 用 dpkg-divert 保存三个 QML 原文件为 `.distrib`。升级 Maliit/Plasma 后需要比较新原文件并重新评估补丁，脚本会对不匹配的源代码报错。
- PulseAudio 由 systemd 激活，禁用用户会话中无用的 X11 音频自启动项。
- Noble 将 hwclock 放入 util-linux-extra，构建显式安装该包；内核日志保存服务给出 30 秒启动时间。
- Python 硬件辅助库位于 `/opt/lubancat-python` 虚拟环境。

## repo 与产物

`.repo/local_manifests/ubuntu-noble.xml` 将真实上游项目 `ubuntu22.04` 的工作路径固定为 `ubuntu24.04`。上游仓库名称及 Git 历史只是来源信息，不是保留的 22.04 构建框架。不要为了改名替换成未经验证的上游仓库；本地修改需自行提交/保存后再同步。

旧 Jammy 产物曾清理以避免误刷。已有 Noble 最小 KDE 镜像不能作为完整 KDE 的构建结果；修改安装清单后，需按上面的步骤重新构建，再进行实板验收。

本次验证包含实板全包升级/清理/重启、用户实屏验收、SDK Kconfig、脚本语法和 Noble ARM64 包依赖模拟；不将依赖模拟写成完整 chroot/rootfs 构建。完整记录见 `../diagnostics/rk3562-noble-wayland/full-upgrade-20260914/README.md`。
