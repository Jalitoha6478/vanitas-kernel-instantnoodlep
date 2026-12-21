# Vanitas Kernel (`instantnoodlep`) 刷机、隐藏 Root 与墓碑配置指南

本文档对应 **Vanitas Kernel (`vanitas-kernel-instantnoodlep`)**，适用于 **OnePlus 8 Pro（`instantnoodlep` / `IN2020` / `IN2023` / `IN2025` / SM8250）** 及各类基于 **Android 16 / LineageOS 23.2** 的第三方 ROM（如 LineageOS 23.2、Evolution X 16、crDroid 等）。

---

## 1. 内核特性与产物说明

- **内核基线**：`LineageOS/android_kernel_oneplus_sm8250`（`lineage-23.2`，Linux `4.19`，精确 Commit 锁定在仓库根目录 [`versions.env`](../versions.env)）
- **编译器与构建策略**：Neutron Clang + LLD，`CONFIG_LTO_NONE=y`（关闭 ThinLTO / CFI / SCS / KFENCE，确保 ARM64 `Image` 体积与 `image_size` 严格低于 SM8250 ABL 64 MiB 边界，避免重启进入高通 900E）
- **Root 框架**：SukiSU-Nova（`builtin-new`，默认开启 `KSU_NOPRINTK` 与 `KSU_HOSTSREDIRECT`，管理器包名 `com.sukisu.nova`；注：KPM 需要 Linux 5.10+，4.19 不启用）
- **内核隐藏**：SUSFS `v2.4.0`（`NON-GKI` Linux 4.19 向后移植，全套 Inline Hook + `SUS_PATH` / `SUS_MOUNT` / `SUS_KSTAT` / `SUS_MAP` / `SPOOF_UNAME` / `SPOOF_CMDLINE_OR_BOOTCONFIG` / `OPEN_REDIRECT` / `PRIORITY_UID_FILTER` / `HIDE_KSU_SUSFS_SYMBOLS`，编译期隐藏全部 KSU/SUSFS 符号）
- **墓碑机制**：原生 `cgroup v2 freezer` + `BINDER_FREEZE`（未集成 Re-Kernel，零 `/proc/rekernel` 暴露）
- **附加特性**：ZRAM ZSTD（`CONFIG_CRYPTO_ZSTD=y`）、TCP BBR + FQ 默认启用、自定义干净内核标识 `-Vanitas` 与构建者署名 `vanitas@instantnoodlep`（无 `+`/`-dirty` 尾缀）

### Release 产物清单

每次在 [GitHub Releases](https://github.com/Jalitoha6478/vanitas-kernel-instantnoodlep/releases) 发布的产物均为 **ROM 无关通用包**（不捆绑任何特定 ROM 的 ramdisk）：

| 文件 | 用途 |
|---|---|
| `AnyKernel3-vanitas-kernel-instantnoodlep-<kver>.zip` | AnyKernel3 通用卡刷包（仅替换 `Image` + `dtb`，保留当前 ROM 的 ramdisk），**主力刷入包** |
| `dtbo.img` | 独立 DTBO 镜像（`page_size=4096`，含 Oplus SM8250 overlay），仅在需要与 LineageOS 23.2 DTBO 同步时按需刷入 |
| `kernel.config` | 当次编译生效的完整 `.config`（供查验配置） |
| `SHA256SUMS.txt` | 所有发布文件的 SHA-256 校验值 |

---

## 2. 刷入前准备与安全备份（强烈建议）

1. **下载并校验产物**：从 Releases 下载 `AnyKernel3-vanitas-kernel-instantnoodlep-*.zip` 与 `SHA256SUMS.txt`，核对哈希一致。
2. **准备配套工具**：
   - **SukiSU-Nova 管理器 APK**：从 [SukiSU-Nova Releases](https://github.com/SukiSU-Nova/SukiSU-Nova/releases) 下载对应版本。
   - **当前 ROM 官方原版 `boot.img`**：用于清理旧 Magisk ramdisk 或异常回滚救砖。
3. **备份当前槽位分区**：在已有 Root 环境下，推荐先用 **Kernel Flasher** 备份当前活动槽位（`a` 或 `b`）的 `boot` 与 `dtbo` 分区镜像并拷贝到电脑。
4. **KonaBess 用户注意**：如果你使用 **KonaBess** 调整过 GPU 降压/超频，请先在 KonaBess 内**导出/备份配置**（刷入新内核会替换 DTB 中的 GPU 频压表，稳定后再重新导入）。

---

## 3. 刷入流程

### 3.1 清理旧 Root 的 ramdisk（仅从 Magisk / 修改过 ramdisk 的方案迁移时需要）

AnyKernel3 会保留你手机当前 `boot` 分区中的 ramdisk。如果此前使用过 Magisk 或其他修改过 ramdisk 的 Root 方案，建议先刷回当前 ROM 官方纯净 `boot.img`，避免残留文件触发隐藏检测：

```powershell
# 查看当前活动槽位（返回 _a 或 _b）
adb shell getprop ro.boot.slot_suffix

# 进入 Bootloader 刷回当前 ROM 的官方原版 boot.img（把 <slot> 替换为 a 或 b）
adb reboot bootloader
fastboot flash boot_<slot> <官方原版 boot.img 路径>
fastboot reboot
```

### 3.2 刷入 AnyKernel3 内核包

以下两种方式任选其一即可：

- **方式一（推荐，手机端直刷）**：
  - 打开 **Kernel Flasher**（若刚还原了纯净 `boot.img` 暂无 Root，请改用方式二），选择当前活动槽位，刷入 `AnyKernel3-vanitas-kernel-instantnoodlep-*.zip` 后重启。
- **方式二（Recovery 侧载 / 卡刷）**：
  - 重启进入第三方 Recovery（如 Lineage Recovery / TWRP / OrangeFox），通过卡刷或 `adb sideload AnyKernel3-vanitas-kernel-instantnoodlep-*.zip` 刷入并重启。

> **关于 `dtbo.img`**：大多数基于 LineageOS 23.2 的 ROM 无需单独刷写 `dtbo.img`；如遇到显示/外设设备树不匹配需强制同步，可在 fastboot 中执行 `fastboot flash dtbo_<slot> dtbo.img`。

### 3.3 异常回滚方式

如果刷入后出现无法开机或异常，长按 **电源键 + 音量减** 进入 fastboot，刷回此前备份的原版 `boot` 镜像即可恢复：

```powershell
fastboot flash boot_<slot> <你备份的或官方原版 boot.img>
fastboot reboot
```

---

## 4. Root 隐藏配置（SukiSU-Nova + SUSFS v2.4.0）

### 4.1 清理旧 Root 残留

刷入新内核并安装 **SukiSU-Nova** 管理器获取 Root 后：
1. 卸载旧的隐藏包名 Root 管理器。
2. 检查 `/data/adb/` 目录，清除不再使用的旧 Magisk 二进制或冲突模块（保留的模块请确认兼容 KernelSU）。

### 4.2 安装与核验 SUSFS 用户态工具

1. 安装适配 **SUSFS v2.4.0** 的用户态管理模块（如 `susfs4ksu-module` 或 SukiSU-Nova 配套 SUSFS 扩展模块），重启生效。
2. 在 SUSFS 面板确认状态：
   - SUSFS 版本：`v2.4.0`（`NON-GKI`）
   - 已启用能力：`SUS_PATH`、`SUS_MOUNT`、`SUS_KSTAT`、`SUS_MAP`、`SPOOF_UNAME`、`SPOOF_CMDLINE_OR_BOOTCONFIG`、`HIDE_KSU_SUSFS_SYMBOLS`、`OPEN_REDIRECT`、`PRIORITY_UID_FILTER`

### 4.3 `userdebug` ROM 必配：隐藏自带 `/system/bin/su`

部分第三方 ROM（例如 Evolution X 官方 `userdebug` 构建）系统分区本身自带 `/system/bin/su`（非 Root 框架植入）。如果不隐藏，银行类应用或安全检测工具会直接报发现 `su` 文件。

可在 SUSFS 的 **`sus_path`** 列表中加入：

```text
/system/bin/su
/system/xbin/su
```

（命令行测试示例：`ksu_susfs add_sus_path /system/bin/su`）

### 4.4 推荐 SUSFS 隐藏项清单

- **Hide SUS Mounts for Non-SU Procs**：开启（自动对非 Root 应用隐藏模块挂载点）
- **AVC Log Spoofing**：开启（自动将 SELinux AVC 日志中的 `ksu` 上下文伪装为 `priv_app`）
- **Spoof Cmdline**：按需将 `/proc/cmdline` 中的 `androidboot.verifiedbootstate=orange` 替换为 `green`
- **Spoof Uname**：默认内核版本串后缀为 `-Vanitas`（无 `+` 和 `-dirty`）；如需对敏感应用隐藏自定义内核名，可在 SUSFS 面板伪装为目标 ROM 原版内核版本串
- **应用配置文件（App Profile）**：仅对真正需要 Root 的应用授权，其余普通应用保持默认 `Umount Modules + 无 SU` 隔离状态
- **用户态配套（按需）**：搭配 Zygisk 实现 + TrickyStore（配合有效 keybox）+ HideMyApplist（HMA）

---

## 5. 原生 Freezer 墓碑后台配置（无 Re-Kernel）

本内核已启用原生 `CONFIG_CGROUP_FREEZER=y`、`CONFIG_FREEZER=y` 及向后移植的 `BINDER_FREEZE` / `BR_FROZEN_REPLY`：

### 5.1 开启 Android 16 原生缓存冻结

在 **设置 → 系统 → 开发者选项 → 暂停执行已缓存的应用** 选择 **已启用**，或通过 ADB 开启：

```powershell
adb shell settings put global cached_apps_freezer enabled
```
（重启生效）

### 5.2 配合 Thanox / Scene

- **建议仅启用一套主力冻结机制**（系统原生 / Thanox / Scene 三选一），避免多套冻结同时接管引发推送延迟或死锁。
- 在 Thanox 或 Scene 中选择原生 **Cgroup v2 Freezer** 模式即可（无需勾选 Re-Kernel）。

---

## 6. 刷机后 ADB 特性核验与 KonaBess 恢复

```powershell
# 1. 内核版本（应无 + 或 -dirty 尾缀）
adb shell uname -a

# 2. TCP BBR 默认生效（应输出 bbr）
adb shell cat /proc/sys/net/ipv4/tcp_congestion_control

# 3. ZRAM 支持 zstd（输出中应包含 zstd）
adb shell cat /sys/block/zram0/comp_algorithm

# 4. cgroup v2 freezer 就绪
adb shell grep freezer /proc/cgroups

# 5. 检查 /proc/kallsyms 是否零 KSU/SUSFS 符号泄漏（需 Root 下自检，正常应无输出）
adb shell "su -c 'grep -iE \"susfs|kernelsu|sukisu|^.* ksu_\" /proc/kallsyms | head'"
```

**KonaBess GPU 配置恢复**：  
确认新内核日常稳定后，在 **KonaBess / KonaBess Next** 中重新导入此前备份的 GPU 频压配置并重打包刷入即可（KonaBess 仅修改 DTB 节点，不影响内核 `Image` 内的 SukiSU-Nova 与 SUSFS）。

---

## 7. 云编译与本地复现

### GitHub Actions 一键云编译

1. Fork 本仓库后，进入 **Actions → Build Vanitas Kernel (instantnoodlep) → Run workflow**。
2. 默认使用 `versions.env` 中锁定的上游 Commit 保证可复现；如需跟进上游更新，可将 `kernel_ref` 或 `sukisu_ref` 设为 `latest` 或指定分支/完整 40 位 SHA。
3. 将 `release_mode` 设为 `prerelease` 或 `release` 即可直接把编译产物发布到仓库的 **Releases** 页面（零 GitHub Actions Artifact / Cache 存储占用）；也可直接推送 `v*` 标签自动触发正式发版。

### 本地构建（WSL2 / Docker）

```powershell
# WSL2 构建（默认发行版可通过 -WslDistro 指定）
.\scripts\run-build.ps1

# Docker 构建（使用独立 Linux ext4 命名卷 vanitas-kernel-work）
.\scripts\run-build.ps1 -Backend Docker
```
