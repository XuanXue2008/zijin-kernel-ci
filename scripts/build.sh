#!/usr/bin/env bash
# =============================================================================
# Xiaomi Civi 1S (zijin) - Linux 5.4.86 CAF qGKI kernel build driver
# Source : MiCode/Xiaomi_Kernel_OpenSource @ zijin-s-oss
# Base   : LA.UM.9.14.r1-18300.05-LAHAINA.QSSI12.0-1 (SM7325 / yupik, lahaina family)
#
# Notes that matter:
#   * This tree is qGKI, NOT a plain defconfig tree. The real entry point is
#     gki_defconfig + arch/arm64/configs/vendor/zijin_QGKI.config merged as a
#     fragment. Running `make zijin_defconfig` does not exist and will fail.
#   * ACK's build/build.sh is absent from MiCode's tree, so build.config.*
#     cannot be used. We drive make directly.
#   * techpack/{audio,camera,display,dataipa,video} IS present -> modules build.
# =============================================================================
set -euo pipefail

KERNEL_DIR="${KERNEL_DIR:-${GITHUB_WORKSPACE:-$PWD}/kernel}"
OUT_DIR="${OUT_DIR:-out}"
DIST_DIR="${DIST_DIR:-dist}"
DEFCONFIG="${DEFCONFIG:-gki_defconfig}"
# Official merge order (scripts/gki/generate_defconfig.sh):
#   gki_defconfig -> <soc>_GKI.config -> <soc>_QGKI.config -> debug.config
# Skipping <soc>_GKI.config drops QCOM_SMEM / QTI_TEE / PINCTRL core services and
# vmlinux then fails with undefined references from sdhci-msm, tz_log, adreno.
FRAGMENTS="${FRAGMENTS:-arch/arm64/configs/vendor/zijin_GKI.config arch/arm64/configs/vendor/zijin_QGKI.config}"
JOBS="${JOBS:-$(nproc)}"
TOOLCHAIN_BIN="${TOOLCHAIN_BIN:-}"
BUILD_MODULES="${BUILD_MODULES:-1}"

export ARCH=arm64
export SUBARCH=arm64
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-zijin-ci}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-github-actions}"
export KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION:-1}"
export LC_ALL=C

log() { printf '\n\033[1;36m[%s] %s\033[0m\n' "$(date -u +%H:%M:%S)" "$*"; }
die() { printf '\n\033[1;31m[FATAL] %s\033[0m\n' "$*" >&2; exit 1; }

# --- toolchain --------------------------------------------------------------
# Deliberate split: clang comes from the LLVM toolchain (absolute path, NOT added
# to PATH), every ELF/binutils tool comes from the distro GNU cross toolchain.
# proton-clang ships aarch64-linux-gnu-ld/ar symlinks pointing at lld/llvm-*;
# if its bin/ dir were on PATH those would shadow GNU ld and links would break.
CLANG="${CLANG:-}"
if [ -z "${CLANG}" ] && [ -n "${TOOLCHAIN_BIN}" ] && [ -x "${TOOLCHAIN_BIN}/clang" ]; then
  CLANG="${TOOLCHAIN_BIN}/clang"
fi
CLANG="${CLANG:-clang}"
[ -x "${CLANG}" ] || command -v "${CLANG}" >/dev/null 2>&1 \
  || die "clang not found (CLANG=${CLANG})"
command -v aarch64-linux-gnu-gcc >/dev/null 2>&1 \
  || die "aarch64-linux-gnu-gcc missing - install gcc-aarch64-linux-gnu (5.4 needs real GNU cross)"

log "clang  : $("${CLANG}" --version | head -1)"
log "gcc    : $(aarch64-linux-gnu-gcc --version 2>/dev/null | head -1 || echo n/a)"
log "make   : $(make --version | head -1)"

[ -d "${KERNEL_DIR}" ] || die "kernel source dir missing: ${KERNEL_DIR}"
cd "${KERNEL_DIR}"
for _f in ${FRAGMENTS}; do
  [ -f "${_f}" ] || die "fragment missing: ${_f}"
done
log "kernel : $(make kernelversion 2>/dev/null) @ $(git rev-parse --short HEAD 2>/dev/null || echo tarball)"

# --- 0. repair dangling symlinks from the Android tree layout ----------------
# techpack/audio ships symlinks whose targets are relative paths into a full
# Android checkout: ../../../../../kernel/msm-5.4/drivers/... . This CI repo IS
# the kernel, so those dangle and clang reports "file not found" for headers
# that actually exist. Re-point them at the same files inside this tree.
log "stage 0/4: repair Android-tree symlinks"
python3 - <<'PYEOF'
import os
marker = '/kernel/msm-5.4/'
fixed = 0
for root, dirs, files in os.walk('.'):
    dirs[:] = [d for d in dirs if not (root == '.' and d == '.git')]
    for name in list(dirs) + list(files):
        p = os.path.join(root, name)
        if not os.path.islink(p) or os.path.exists(p):
            continue
        t = os.readlink(p)
        if marker not in t:
            continue
        sub = t.split(marker, 1)[1]
        rel = os.path.relpath(sub, os.path.dirname(p))
        os.unlink(p)
        os.symlink(rel, p)
        print('  fixed %s -> %s' % (p, rel))
        fixed += 1
print('  symlinks repaired:', fixed)
PYEOF

# 5.4 does not understand LLVM=1; and we intentionally let Kbuild derive
# ld/ar/nm/objcopy from CROSS_COMPILE so GNU binutils handles the ELF side.
MAKE_ARGS=(
  ARCH=arm64
  O="${OUT_DIR}"
  CC="${CLANG}"
  CROSS_COMPILE=aarch64-linux-gnu-
  CLANG_TRIPLE=aarch64-linux-gnu-
)

rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}" "${DIST_DIR}"

# --- 1. base config ---------------------------------------------------------
log "stage 1/4: ${DEFCONFIG}"
make "${MAKE_ARGS[@]}" "${DEFCONFIG}"

# --- 2. merge vendor fragment ----------------------------------------------
# scripts/gki/fragment_allyesconfig.sh is missing from this OSS drop. Its job is
# to produce an "allyes" copy of the platform GKI fragment with every =m forced
# to =y, so the core services (QCOM_SCM, QCOM_SMEM, QCOM_LLCC, HH_*, ...) become
# built-in. Without it they stay modules while their callers are built-in and
# vmlinux fails with ~80 undefined symbols. The QGKI fragment is left untouched.
MERGE_LIST=()
for _f in ${FRAGMENTS}; do
  case "$(basename "${_f}")" in
    *_QGKI.config)
      MERGE_LIST+=("${_f}")
      ;;
    *_GKI.config)
      _af="${OUT_DIR}/$(basename "${_f}" .config)_allyes.config"
      sed 's/=m$/=y/' "${_f}" > "${_af}"
      log "  allyes: $(basename "${_f}") -> $(basename "${_af}") (=m -> =y)"
      MERGE_LIST+=("${_af}")
      ;;
    *)
      MERGE_LIST+=("${_f}")
      ;;
  esac
done

log "stage 2/4: merge ${MERGE_LIST[*]}"
scripts/kconfig/merge_config.sh -m -O "${OUT_DIR}" \
  "${OUT_DIR}/.config" "${MERGE_LIST[@]}"

log "stage 2b/4: olddefconfig"
make "${MAKE_ARGS[@]}" olddefconfig
cp -f "${OUT_DIR}/.config" "${DIST_DIR}/kernel.config" 2>/dev/null || true

# Sanity: prove the fragment actually landed, otherwise we silently build GKI-only.
grep -q '^CONFIG_QCOM_LLCC_PERFMON' "${OUT_DIR}/.config" \
  || log "WARN: vendor fragment markers not found in .config - merged config may be degenerate"
printf '  CONFIG_LOCALVERSION=%s\n' "$(grep -m1 '^CONFIG_LOCALVERSION=' "${OUT_DIR}/.config" || echo '(unset)')"

# --- 3. kernel image --------------------------------------------------------
log "stage 3/4: Image (-j${JOBS})"
set -o pipefail
make "${MAKE_ARGS[@]}" -j"${JOBS}" Image 2>&1 | tee "${DIST_DIR}/build-image.log"

# --- 4. modules (techpack audio/camera/display) ----------------------------
if [ "${BUILD_MODULES}" = "1" ]; then
  log "stage 4/4: modules (-j${JOBS})"
  make "${MAKE_ARGS[@]}" -j"${JOBS}" modules 2>&1 | tee "${DIST_DIR}/build-modules.log"
else
  log "stage 4/4: modules skipped (BUILD_MODULES=0)"
fi

# --- collect ---------------------------------------------------------------
log "collecting artifacts"
cp -v "${OUT_DIR}/arch/arm64/boot/Image" "${DIST_DIR}/" 2>/dev/null || die "Image not produced"
[ -f "${OUT_DIR}/arch/arm64/boot/Image.gz" ] && cp -v "${OUT_DIR}/arch/arm64/boot/Image.gz" "${DIST_DIR}/" || true
cp -v "${OUT_DIR}/.config" "${DIST_DIR}/kernel.config"
[ -f "${OUT_DIR}/System.map" ] && cp -v "${OUT_DIR}/System.map" "${DIST_DIR}/" || true
[ -f "${OUT_DIR}/vmlinux" ] && cp -v "${OUT_DIR}/vmlinux" "${DIST_DIR}/" || true

log "DONE - artifacts:"
ls -lh "${DIST_DIR}"
