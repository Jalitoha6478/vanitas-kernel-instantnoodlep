# Vanitas Kernel (`vanitas-kernel-instantnoodlep`)

[![Build Vanitas Kernel](https://github.com/Jalitoha6478/vanitas-kernel-instantnoodlep/actions/workflows/build-kernel.yml/badge.svg)](https://github.com/Jalitoha6478/vanitas-kernel-instantnoodlep/actions/workflows/build-kernel.yml)
[![Latest Release](https://img.shields.io/github/v/release/Jalitoha6478/vanitas-kernel-instantnoodlep?include_prereleases)](https://github.com/Jalitoha6478/vanitas-kernel-instantnoodlep/releases)
[![License: GPL v2](https://img.shields.io/badge/License-GPL_v2-blue.svg)](LICENSE)

[中文说明](#中文说明) | [English](#english)

---

## 中文说明

适用于 **OnePlus 8 Pro（`instantnoodlep` / `IN2020` / `IN2023` / `IN2025` / SM8250）**、面向 **Android 16 / LineageOS 23.2 系 ROM**（如 LineageOS 23.2、Evolution X 16、crDroid 等）的可复现开源内核构建工程。

### 核心特性

- **基线内核**：[`LineageOS/android_kernel_oneplus_sm8250`](https://github.com/LineageOS/android_kernel_oneplus_sm8250)（`lineage-23.2`，Linux `4.19`）
- **Root 框架**：[`SukiSU-Nova`](https://github.com/SukiSU-Nova/SukiSU-Nova)（`builtin-new`，默认开启 `KSU_NOPRINTK` 与 `KSU_HOSTSREDIRECT`，管理器包名 `com.sukisu.nova`；注：SukiSU-Nova 的 KPM 需 Linux 5.10+，4.19 不适用）
- **内核隐藏**：向后移植 **SUSFS v2.4.0** 至 Linux 4.19（独立补丁 [`patches/0001-susfs-v2.4.0-4.19.patch`](patches/0001-susfs-v2.4.0-4.19.patch)，含全套 Inline Hook 与编译期 `kallsyms` 符号隐藏，默认发布版 `/proc/kallsyms` 零 KSU/SUSFS 暴露）
- **墓碑机制**：原生 `cgroup v2 freezer` + `BINDER_FREEZE`（未集成 Re-Kernel，零 `/proc/rekernel` 痕迹）
- **稳定与优化**：
  - 遵循 SM8250 ABL 64 MiB 镜像对齐边界，采用 `CONFIG_LTO_NONE=y` 并关闭 CFI/SCS/KFENCE，避免重启 900E 崩溃
  - ZRAM ZSTD（`CONFIG_CRYPTO_ZSTD=y`）
  - TCP BBR + FQ 默认启用（`CONFIG_DEFAULT_BBR=y`）
  - 自定义干净版本尾缀 `-Vanitas` 与构建署名 `vanitas@instantnoodlep`（去除 `+` / `-dirty`）
- **ROM 通用产物**：仅输出与特定 ROM ramdisk 解耦的通用交付物：`AnyKernel3-vanitas-kernel-instantnoodlep-*.zip`、`dtbo.img`、`kernel.config`、`SHA256SUMS.txt`
- **可复现与自动化 CI**：通过 [`versions.env`](versions.env) 锁定上游 Commit SHA，内建 `scripts/verify.sh` 自动门禁（校验 `Image < 64 MiB`、`.config` 断言、编译期 `kallsyms` 零泄漏）；GitHub Actions **零 Artifact、零 Cache 占用**，产物直接发布至 [GitHub Releases](https://github.com/Jalitoha6478/vanitas-kernel-instantnoodlep/releases)

### 快速刷入

1. 前往 [Releases](https://github.com/Jalitoha6478/vanitas-kernel-instantnoodlep/releases) 下载 `AnyKernel3-vanitas-kernel-instantnoodlep-*.zip` 并核对 `SHA256SUMS.txt`。
2. **重要**：如果当前系统曾刷过 Magisk 或其他修改过 `boot` ramdisk 的 Root 方案，请先刷回当前 ROM 的官方原版 `boot.img` 还原纯净 ramdisk。
3. 使用 **Kernel Flasher** 或第三方 Recovery 刷入 `AnyKernel3-*.zip` 并重启（不会改写 ROM 的 ramdisk）。
4. 完整刷机、SUSFS 隐藏、隐藏 `userdebug` ROM 自带 `/system/bin/su`、原生 Freezer 墓碑与 KonaBess 恢复教程，详见 **[docs/GUIDE.md](docs/GUIDE.md)**。

### GitHub Actions 云编译

- **正式发版**：推送任意 `v*` 标签（例如 `git tag v1.0.0 && git push origin v1.0.0`），CI 将自动使用 `versions.env` 锁定版本编译、通过门禁并发布正式 GitHub Release（标签含 `-rc` / `-beta` / `-alpha` 时自动标记为 Pre-release）。
- **手动触发**：进入仓库 **Actions → Build Vanitas Kernel (instantnoodlep) → Run workflow**，可按需配置以下参数：

| 参数 | 默认值 | 说明 |
|---|---|---|
| `release_mode` | `none` | `none`（仅编译校验不发版）/ `prerelease`（发预发布）/ `release`（发正式版） |
| `release_tag` | *(留空自动生成)* | 发布模式非 `none` 时的自定义 Tag 名 |
| `kernel_ref` | `pinned` | `pinned`（锁定 SHA）/ `latest`（跟踪 `lineage-23.2` 最新）/ 任意分支或 40 位 SHA |
| `sukisu_ref` | `pinned` | `pinned`（锁定 SHA）/ `latest`（跟踪 `builtin-new` 最新）/ 任意分支或 40 位 SHA |
| `localversion` | `-Vanitas` | 自定义 `CONFIG_LOCALVERSION` 尾缀 |
| `susfs_enable_log` | `false` | 调试用：开启 `CONFIG_KSU_SUSFS_ENABLE_LOG` |
| `ksu_debug` | `false` | 调试用：开启 `CONFIG_KSU_DEBUG` 并关闭 `CONFIG_KSU_NOPRINTK` |

### 本地编译（Linux / WSL2 / Docker）

```bash
# Linux / WSL2
bash scripts/build.sh
```

```powershell
# Windows (WSL2 或 Docker)
.\scripts\run-build.ps1
.\scripts\run-build.ps1 -Backend Docker
```

### 目录结构

- [`versions.env`](versions.env) — 上游内核、SukiSU-Nova、AnyKernel3 与工具链锁定版本清单
- [`configs/custom.config`](configs/custom.config) — 内核自定义配置片段
- [`patches/0001-susfs-v2.4.0-4.19.patch`](patches/0001-susfs-v2.4.0-4.19.patch) — SUSFS v2.4.0 Linux 4.19 移植补丁
- [`scripts/build.sh`](scripts/build.sh) — 拉取、打补丁、编译与元数据生成主脚本
- [`scripts/verify.sh`](scripts/verify.sh) — 编译后自动化安全与配置门禁校验脚本
- [`scripts/package.sh`](scripts/package.sh) — `AnyKernel3` 与 `dtbo.img` 打包及校验脚本
- [`scripts/run-build.ps1`](scripts/run-build.ps1) — Windows 侧一键构建封装（WSL2 / Docker）
- [`docker/Dockerfile`](docker/Dockerfile) — 可移植 Ubuntu 24.04 + Neutron Clang 构建镜像
- [`.github/workflows/build-kernel.yml`](.github/workflows/build-kernel.yml) — GitHub Actions 自动化编译与 Release 发布工作流
- [`docs/GUIDE.md`](docs/GUIDE.md) — 完整中文刷机、隐藏 Root 与墓碑配置指南

---

## English

Reproducible open-source kernel builder for **OnePlus 8 Pro (`instantnoodlep` / `IN2020` / `IN2023` / `IN2025` / SM8250)** targeting **Android 16 / LineageOS 23.2-based ROMs** (LineageOS 23.2, Evolution X 16, crDroid, etc.).

### Features

- **Kernel Base**: [`LineageOS/android_kernel_oneplus_sm8250`](https://github.com/LineageOS/android_kernel_oneplus_sm8250) (`lineage-23.2`, Linux `4.19`)
- **Root**: [`SukiSU-Nova`](https://github.com/SukiSU-Nova/SukiSU-Nova) (`builtin-new`, `KSU_NOPRINTK=y`, `KSU_HOSTSREDIRECT=y`, manager `com.sukisu.nova`; note: KPM requires Linux 5.10+ upstream and is not applicable on 4.19)
- **Kernel Hiding**: Backported **SUSFS v2.4.0** for Linux 4.19 ([`patches/0001-susfs-v2.4.0-4.19.patch`](patches/0001-susfs-v2.4.0-4.19.patch)) with full inline hooks and compile-time `kallsyms` symbol hiding (0 exposed KSU/SUSFS symbols in release builds)
- **Freezer / Tombstone**: Native `cgroup v2 freezer` + `BINDER_FREEZE` (no Re-Kernel)
- **Stability & Tweaks**: `CONFIG_LTO_NONE=y` with CFI/SCS/KFENCE disabled to keep ARM64 `Image` safely under the 64 MiB SM8250 ABL limit, ZRAM ZSTD (`CONFIG_CRYPTO_ZSTD=y`), default TCP BBR + FQ, clean `-Vanitas` version string (`vanitas@instantnoodlep`, no `+` or `-dirty`)
- **ROM-Agnostic Deliverables**: Publishes `AnyKernel3-vanitas-kernel-instantnoodlep-*.zip`, `dtbo.img`, `kernel.config`, and `SHA256SUMS.txt` directly to [GitHub Releases](https://github.com/Jalitoha6478/vanitas-kernel-instantnoodlep/releases) (zero GitHub Actions artifact/cache storage usage)
- **Reproducible & Verified CI**: Upstream revisions are pinned in [`versions.env`](versions.env) (overridable via `workflow_dispatch`), and every build runs automated gates in [`scripts/verify.sh`](scripts/verify.sh) checking ARM64 `Image < 64 MiB`, `.config` assertions, clean `kernel.release`, and compile-time `kallsyms` symbol hiding

### Flashing Quickstart

1. Download `AnyKernel3-vanitas-kernel-instantnoodlep-*.zip` and `SHA256SUMS.txt` from [Releases](https://github.com/Jalitoha6478/vanitas-kernel-instantnoodlep/releases) and verify checksums.
2. If you previously used Magisk or another ramdisk-patching root solution, flash your ROM's stock `boot.img` first so the ramdisk is clean.
3. Flash `AnyKernel3-*.zip` via **Kernel Flasher** or custom recovery, then reboot and install the **SukiSU-Nova** manager APK.
4. For detailed SUSFS hiding, freezer, and KonaBess notes, see [docs/GUIDE.md](docs/GUIDE.md) (Chinese).

### Cloud & Local Builds

- **Release Tag Build**: Push a `v*` tag (e.g. `v1.0.0`) to automatically build, verify, and publish a GitHub Release.
- **Manual Workflow Dispatch**: Run **Build Vanitas Kernel (instantnoodlep)** in the Actions tab with optional overrides (`release_mode`, `release_tag`, `kernel_ref`, `sukisu_ref`, `localversion`, `susfs_enable_log`, `ksu_debug`).
- **Local Build**: Run `bash scripts/build.sh` on Linux/WSL2, or `.\scripts\run-build.ps1 -Backend Docker` on Windows.

---

## Credits & Disclaimer

- [LineageOS](https://github.com/LineageOS/android_kernel_oneplus_sm8250) — OnePlus SM8250 Linux 4.19 kernel base
- [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) — KernelSU root implementation
- [SUSFS](https://gitlab.com/simonpunk/susfs4ksu) — Kernel-level root hiding framework
- [AnyKernel3](https://github.com/osm0sis/AnyKernel3) — ROM-agnostic kernel flashing template
- [Neutron Toolchains](https://github.com/Neutron-Toolchains/clang-build-catalogue) — Clang/LLVM toolchain

> **Disclaimer**: Flashing custom kernels carries inherent risks. Always back up your current `boot` and `dtbo` partitions before flashing. Released under the [GNU General Public License v2.0](LICENSE).
