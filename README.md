# zijin kernel CI — Xiaomi Civi 1S 内核编译

在 GitHub Actions 上编译 **小米 Civi 1S（zijin / 2109119BC）** 的内核，产物为 `Image` 与 `techpack` 模块。

## 事实基础（都经过核对，不是猜的）

| 项 | 值 | 核对方式 |
|---|---|---|
| 机型代号 | `zijin`（不是 `zircon`，后者是另一台 MTK 机） | MiCode README 机型表 |
| 源码仓库 | `MiCode/Xiaomi_Kernel_OpenSource` | 分支存在性 API 查询 |
| 分支 | `zijin-s-oss`，HEAD `0091b8a2` | `GET /branches/zijin-s-oss` |
| 内核版本 | **5.4.86** | 分支 Makefile 的 VERSION/PATCHLEVEL/SUBLEVEL |
| 平台基线 | `LA.UM.9.14.r1-18300.05-LAHAINA.QSSI12.0-1` | MiCode README |
| SoC | SM7325（778G+，yupik，属 lahaina 家族） | 机型规格 |
| 配置入口 | `gki_defconfig` + `vendor/zijin_QGKI.config` | `arch/arm64/configs/vendor/` 列表 |
| techpack | audio / camera / display / dataipa / video **齐全** | `techpack/` 目录列表 |

## 三个必须知道的坑

1. **没有 `zijin_defconfig`。** 这是 qGKI 树，`make zijin_defconfig` 会直接报错。正确做法是
   `gki_defconfig` 打底，再用 `scripts/kconfig/merge_config.sh` 合并 `vendor/zijin_QGKI.config` 片段。
2. **`build/build.sh` 缺失。** 官方 `build.config.msm.lahaina` 依赖 ACK 的构建脚本，而 MiCode 没提供这个目录，
   所以走不通构建系统，只能用 `make` 直接驱动。
3. **5.4 内核不认识 `LLVM=1`。** 那是 5.10+ 的写法。必须显式传 `CC=clang CROSS_COMPILE=aarch64-linux-gnu-`
   以及各 `llvm-*` 工具。

## 工具链

`proton-clang`（clang 12.0.5 + binutils），匹配 5.4 CAF 内核的时代。5.4 仍需一套 GNU 交叉工具链来生成
部分 libgcc / 汇编产物，proton-clang 自带 `aarch64-linux-gnu-*` wrapper，无需另装 GCC。

## 用法

1. 把本目录推到一个 GitHub 仓库（public 或 private 均可，private 会消耗 Actions 额度）。
2. Actions → **Build zijin kernel** → Run workflow。
3. 可调参数：
   - `fragment`：换配置片段（如 `vendor/zijin_GKI.config`）
   - `build_modules`：是否编译模块，默认开
   - `keep_going`：给 `KCFLAGS=-Wno-error`，用来扛过把 warning 当 error 的第三方代码
4. 成功后在 run 页面的 Artifacts 下载 `zijin-kernel-<n>`。
5. 失败时下载 `zijin-failure-logs-<n>`，里面有 `build-image.log` 的完整编译日志。

## 预期与边界

- **耗时**：4 vCPU runner 上约 45–75 分钟（含模块）。
- **产物只到 `Image`。** 不生成 `boot.img` / `dtbo.img`。要可刷的 boot，还需用 AnyKernel3 或
  `magiskboot` / `unpack_bootimg` 把 `Image` 装回原厂 boot 的分区布局（本仓库不含这一步）。
- **能编译 ≠ 能开机。** 首次产物务必保留原厂 boot.img，用 `fastboot boot` 临时引导验证，别直接 `flash`。
- MiCode 的 OSS 树不含部分闭源固件，某些 vendor 符号可能缺；若模块段报错，先用 `build_modules=false` 验证内核本体能过。
