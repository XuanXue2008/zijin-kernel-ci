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
| 配置入口 | `gki_defconfig` → `vendor/zijin_GKI.config` → `vendor/zijin_QGKI.config` | `generate_defconfig.sh` 的合并顺序注释 |
| techpack | audio / camera / display / dataipa / video **齐全** | `techpack/` 目录列表 |

## 三个必须知道的坑

1. **没有 `zijin_defconfig`。** 这是 qGKI 树，`make zijin_defconfig` 会直接报错。正确做法是
   `gki_defconfig` 打底，再用 `scripts/kconfig/merge_config.sh` 合并 `vendor/zijin_QGKI.config` 片段。
2. **`build/build.sh` 缺失**，`scripts/gki/fragment_allyesconfig.sh` 和 `envsetup.sh` 也缺。 官方 `build.config.msm.lahaina` 依赖 ACK 的构建脚本，而 MiCode 没提供这个目录，
   所以走不通构建系统，只能用 `make` 直接驱动。
3. **5.4 内核不认识 `LLVM=1`。** 那是 5.10+ 的写法。必须显式传 `CC=clang CROSS_COMPILE=aarch64-linux-gnu-`
   以及各 `llvm-*` 工具。

## 工具链（两边分工，别混）

| 角色 | 来源 | 用途 |
|---|---|---|
| `CC` | `proton-clang/bin/clang`（实测 **clang 13.0.0**，**绝对路径**） | 编译所有 C 代码 |
| `CROSS_COMPILE` | `apt: gcc-aarch64-linux-gnu` 的 `/usr/bin/aarch64-linux-gnu-*` | ld / ar / nm / objcopy / libgcc |

**不要把 `proton-clang/bin` 加进 PATH。** 它带 `aarch64-linux-gnu-ld`、`-ar` 等符号链接指向 lld/llvm，
一旦进 PATH 就会顶掉 GNU ld，链接阶段会出难查的错误。脚本因此用绝对路径指定 clang，PATH 只留 `/usr/bin`。

## 已踩过的坑

| # | 现象 | 根因 | 修法 |
|---|---|---|---|
| 1 | Build 2 分钟就挂，`aarch64-linux-gnu-gcc not found` | proton-clang 不含 GCC，只含 LLVM + ld 软链 | apt 装 `gcc-aarch64-linux-gnu`，clang 走绝对路径 |
| 2 | ~~`coresight-byte-cntr.c:642: too few arguments ... expected 3, have 2`~~ | **误判，已撤销。** 当时配置残缺，`CONFIG_USB_F_QDSS` 没开，`usb_qdss.h` 走了 `#else` 的 3 参数 stub；补齐 GKI 配置后走 2 参数真身，原调用本来就对。当时的 sed 补丁反而导致 run #6 报 `too many arguments` | 删掉补丁，不动源码 |

| 3 | vmlinux 链接失败：`undefined reference to msm_spare_read / qtee_shmbridge_deregister / qcom_clk_dump / qcom_smem_get` | 只合并了 `_QGKI.config`，**漏掉 `_GKI.config`**。后者才是提供 QCOM_SMEM / QTI_TEE / PINCTRL 核心服务的一层，`sdhci-msm`、`tz_log`、`adreno` 这些 built-in 驱动调用它们时全部悬空 | 按官方顺序合并 `gki_defconfig → GKI.config → QGKI.config` |
| 4 | vmlinux 链接失败，79 个符号：`qcom_scm_* / qtee_shmbridge_* / qcom_smem_get / llcc_* / hh_* / usb_qdss_* / msm_minidump_*`（242 处引用） | `_GKI.config` 里有 **206 个 `=m`**（含 `QCOM_SCM=m`、`QCOM_SMEM=m`、`QCOM_LLCC=m`）。官方 `generate_defconfig.sh` 会先跑 `fragment_allyesconfig.sh` 把这些 `=m` 转成 `=y` 再合并；该脚本在 OSS 树里**缺失**，我直接合并了原始片段，于是核心服务全是模块，而调用者（sdhci-msm、adreno、pstore 等）是 built-in | `build.sh` 自己生成 allyes 副本：`sed 's/=m$/=y/'` 后再 merge，QGKI 片段不动 |
| 5 | modules 阶段：`techpack/audio/soc/pinctrl-wcd.c:19: fatal error: 'pinctrl-utils.h' file not found` | `techpack/audio` 里有 3 个 symlink 的 target 是 Android 整树的相对路径 `../../../../../kernel/msm-5.4/drivers/...`，在「仓库根就是内核」的 CI 里全部悬空（文件其实都在本树里） | `build.sh` stage 0 遍历并重定向带 `/kernel/msm-5.4/` 的悬空 symlink 到本树真实文件，幂等 |
| 6 | Build 成功但 `Upload artifacts` 报 `No files were found with the provided path: dist/Image` | `build.sh` 里 `cd kernel` 后产物落在 `kernel/dist/`，而 workflow 的 upload 路径写的是 `dist/...`（相对 repo 根）。是路径写错，不是构建失败 | workflow 的 artifact 路径改为 `kernel/dist/...`，并补上 `build-modules.log` |

坑 #2 的教训：**在配置没补齐之前看到的"源码 bug"可能是假象。** 条件编译会切换声明形态，缺一个 CONFIG 就能让正确的调用看起来像错的。先修配置，再谈改源码。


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
