# Noble ARM64 Maliit 修复

SDK rootfs 自动安装 `../packages/arm64/maliit/maliit-keyboard_2.3.1-5build2+lubancat2_arm64.deb`。
仅在 KDE ARM64 目标安装；缺包、校验失败或安装版本不符会中止镜像构建，不会悄悄使用原版。
基础 tarball 可复用；已有 rootfs img 会被 SDK 直接复用，需按上级 readme 备份旧 img 后重建。

## 修复范围

`0001-candidate-safety.patch` 基于上游 2.3.1：

- 拼音首候选索引为 2，但非法/不完整拼音可能只有两项；回退到用户原始输入，避免越界崩溃。
- 异步拼音结果过期时改为计算最新预编辑文本，避免旧结果无限重复与日志暴涨。
- 清空候选时复用列表，避免丢失旧列表指针产生泄漏。
- 编辑距离缓冲区为 `length + 1` 个整数分配空间，避免末尾写越界。

`0002-pinyin-disable-preedit-reentry.patch` 为简体拼音覆盖 `restorePreedit()` 返回 false，与同版日文/繁体注音插件保持一致。通用的词恢复逻辑会在退格后额外删除已提交文字并把它变回预编辑；Konsole 中会导致中文反复回到候选栏。此修改让已提交文字交给应用逐字删除，未选词的拼音继续在预编辑区逐字母删除。

构建替换 Noble 原包中的主程序、Maliit 插件和简体拼音插件，保留其他语言插件、词库、QML、翻译、依赖和维护脚本。
构建产物不包含测试程序或编译工具。SDK 的 Wayland 环境、GPU 渲染、日志级别及按钮配置由 overlay 单独提供。

## 源码及重建

`maliit-keyboard-2.3.1.tar.xz` 是前一会话下载的上游
<https://codeload.github.com/maliit/keyboard/tar.gz/refs/tags/2.3.1> 重新压缩归档，包含上游许可证。
`SHA256SUMS` 校验源归档；构建脚本也校验以下 Noble 原包：

```text
f19330d90155f822db685ccab606e062770a64a9c3f1d4f67a27862a29c93aa8  maliit-keyboard_2.3.1-5build2_arm64.deb
```

在 Ubuntu 24.04 ARM64 开发板或 ARM64 chroot 中安装编译依赖，普通用户构建：

```sh
sudo apt-get install --no-install-recommends build-essential cmake pkg-config \
    patch python3 xz-utils qtdeclarative5-dev qtquickcontrols2-5-dev \
    qtmultimedia5-dev qtfeedback5-dev maliit-framework-dev \
    libhunspell-dev libpresage-dev libpinyin15-dev maliit-keyboard
apt-get download maliit-keyboard=2.3.1-5build2
./build-package.sh ./maliit-keyboard_2.3.1-5build2_arm64.deb \
    ./build-lubancat ./output
```

工作目录必须不存在；默认双任务编译，可用 `BUILD_JOBS` 调整。2 GiB 内存开发板同时运行 KDE 时需要临时交换空间（本次使用 1 GiB），或先停止桌面并使用 `BUILD_JOBS=1`，避免编译触发 OOM。脚本不需要 sudo，不安装产物，不改正在运行的桌面。
只在回归测试通过后生成 deb。将产物复制回 `packages/arm64/maliit/` 后更新该目录 `SHA256SUMS`。
全新基础系统和复用旧基础包均在 `mk-ubuntu-rootfs.sh` 的最后配置阶段安装修复包。

## 回归测试

- `queue`：连续提交 `n`、`ni`、`nihao`，要求最终候选包含“你好”，回调不超过 3 次且停止重复。
- `boundary`：非法拼音 `v` 对应不足三项的候选列表，连续处理 10001 次，要求不崩溃并保留原始输入。
- `backspace`：使用真正的 AbstractTextEditor 和拼音插件，模拟终端尚未回报更新的 surrounding text。提交中文后退格、删除词尾空格均只发一个应用退格；预编辑 `nihao` 删除为 `niha`，删除最后一个 `n` 时不重新恢复之前的中文。
- 实板通过原生 Wayland 应用验证候选上屏，检查运行进程环境、GPU 映射及重复显示/收起。

测试与部署记录保存在 SDK 根目录 `diagnostics/keyboard-wayland-20260916/`。完整镜像重建和刷机验收是另一项验证，不等同于包编译或当前板部署。

第一版 `+lubancat1` 曾在 RK3562 上完成全新源码编译、安装及整板重启，上屏和短时压力测试通过，但遗漏了“提交中文后退格”的验收。第二版 `+lubancat2` 增加上述修复和测试，记录见 `diagnostics/keyboard-backspace-20260916/README.md`；原版安装包已移至该诊断目录供回退。第二版通过重启 Maliit 生效，不需要中断用户现有终端；完整 rootfs img 仍需单独重建。
