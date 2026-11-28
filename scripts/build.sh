#!/usr/bin/env bash
# usage: build.sh FIRMWARE   (e.g. B4.1-260928-1204, see config/firmwares.list)
set -euo pipefail

FW="${1:?firmware}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/work"
DIST="$ROOT/dist"
STOCK="$WORK/stock"
CHECKOUT="$WORK/checkout"
KERNEL="$WORK/Nothing-kernel"
TOOLCHAIN="$CHECKOUT/prebuilts/clang/host/linux-x86"
SUKISU="$WORK/SukiSU-Nova"
SUSFS="$WORK/susfs4ksu"
OUT="$WORK/out"

# shellcheck disable=SC1091
source "$ROOT/config/versions.env"
KERNEL_SHA="$(awk -v f="$FW" '$1 == f {print $2}' "$ROOT/config/firmwares.list")"
if [ -z "$KERNEL_SHA" ]; then
    echo "Firmware $FW is not in config/firmwares.list" >&2
    exit 1
fi

mkdir -p "$STOCK"
bash "$ROOT/scripts/fetch_stock.sh" "$FW" "$STOCK"
KERNEL_EXPECTED_RELEASE="$(cat "$STOCK/release")"
STOCK_SIGNING_CERT="$STOCK/signing.pem"

checkout_pinned() {
    local repo="$1" ref="$2" sha="$3" dest="$4"
    git clone --depth=1 --branch "$ref" "$repo" "$dest"
    if [ "$(git -C "$dest" rev-parse HEAD)" != "$sha" ]; then
        git -C "$dest" fetch --depth=1 origin "$sha"
        git -C "$dest" checkout --detach "$sha"
    fi
    test "$(git -C "$dest" rev-parse HEAD)" = "$sha"
}

mkdir -p "$WORK" "$DIST" "$CHECKOUT" "$OUT"
(
    cd "$CHECKOUT"
    repo init -u "$TOOLCHAIN_MANIFEST_REPO" -b "$TOOLCHAIN_MANIFEST_REF" --depth=1
    repo sync -c -j"$(nproc)" prebuilts/clang/host/linux-x86
)
checkout_pinned "$KERNEL_REPO" "$KERNEL_REF" "$KERNEL_SHA" "$KERNEL"
test -x "$TOOLCHAIN/$CLANG_REV/bin/clang"
checkout_pinned "$SUKISU_REPO" "$SUKISU_REF" "$SUKISU_SHA" "$SUKISU"
checkout_pinned "$SUSFS_REPO" "$SUSFS_REF" "$SUSFS_SHA" "$SUSFS"

if ! grep -q '^config KSU_SUSFS$' "$SUKISU/kernel/Kconfig"; then
    echo "Pinned SukiSU source does not contain its SUSFS integration" >&2
    exit 1
fi

SUSFS_PATCH="$SUSFS/kernel_patches/50_add_susfs_in_gki-android14-6.1.patch"
fix_namespace_reject() {
    python3 - "$KERNEL/fs/namespace.c" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text()
include_anchor = "#include <linux/mnt_idmapping.h>\n"
mount_anchor = '#include "internal.h"\n'
if source.count(include_anchor) != 1 or source.count(mount_anchor) != 1:
    raise SystemExit("Unexpected namespace.c include layout")
if (
    "extern bool susfs_is_current_ksu_domain(void);" in source
    or "#include <linux/susfs_def.h>" in source
):
    raise SystemExit("SUSFS namespace declarations already exist")
source = source.replace(
    include_anchor,
    include_anchor
    + "#ifdef CONFIG_KSU_SUSFS\n"
    + "#include <linux/susfs_def.h>\n"
    + "#endif // #ifdef CONFIG_KSU_SUSFS\n",
    1,
)
source = source.replace(
    mount_anchor,
    mount_anchor
    + "\n#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT\n"
    + "extern bool susfs_is_current_ksu_domain(void);\n"
    + "extern struct static_key_true susfs_is_sdcard_android_data_not_decrypted;\n"
    + "#define CL_COPY_MNT_NS BIT(25) /* used by copy_mnt_ns() */\n"
    + "#endif // #ifdef CONFIG_KSU_SUSFS_SUS_MOUNT\n",
    1,
)
path.write_text(source)
PY
}

# Older 6.1 sublevels lack the <linux/dma-buf.h> include the hunk anchors on.
fix_proc_base_reject() {
    python3 - "$KERNEL/fs/proc/base.c" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text()
anchor = "#include <trace/events/oom.h>\n"
if source.count(anchor) != 1 or "#include <linux/susfs_def.h>" in source:
    raise SystemExit("Unexpected proc/base.c include layout")
block = (
    "#if defined(CONFIG_KSU_SUSFS_SUS_MAP) || defined(CONFIG_KSU_SUSFS_OPEN_REDIRECT)\n"
    "#include <linux/susfs_def.h>\n"
    "#endif // #if defined(CONFIG_KSU_SUSFS_SUS_MAP) || defined(CONFIG_KSU_SUSFS_OPEN_REDIRECT)\n"
    "\n"
)
path.write_text(source.replace(anchor, block + anchor, 1))
PY
}

if ! patch -d "$KERNEL" --batch --forward -p1 < "$SUSFS_PATCH"; then
    for reject in $(find "$KERNEL" -name '*.rej' -print); do
        case "${reject#"$KERNEL"/}" in
            fs/namespace.c.rej)
                grep -q '^@@ -32,11 +32,21 @@' "$reject" && [ "$(grep -c '^@@' "$reject")" = 1 ] &&
                    fix_namespace_reject ;;
            fs/proc/base.c.rej)
                grep -q '^@@ -100,6 +100,10 @@' "$reject" && [ "$(grep -c '^@@' "$reject")" = 1 ] &&
                    fix_proc_base_reject ;;
            *) false ;;
        esac || { echo "Unexpected SUSFS patch reject: $reject" >&2; cat "$reject" >&2; exit 1; }
        rm "$reject"
    done
fi
grep -q '#include <linux/susfs_def.h>' "$KERNEL/fs/proc/base.c"
grep -q 'susfs_is_current_ksu_domain' "$KERNEL/fs/namespace.c"
cp -a "$SUSFS/kernel_patches/fs/." "$KERNEL/fs/"
cp -a "$SUSFS/kernel_patches/include/linux/." "$KERNEL/include/linux/"

if [ -e "$KERNEL/drivers/kernelsu" ]; then
    echo "drivers/kernelsu already exists; refusing to overwrite it" >&2
    exit 1
fi
ln -s "$SUKISU/kernel" "$KERNEL/drivers/kernelsu"
grep -qF 'obj-$(CONFIG_KSU) += kernelsu/' "$KERNEL/drivers/Makefile" ||
    printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$KERNEL/drivers/Makefile"
grep -qF 'source "drivers/kernelsu/Kconfig"' "$KERNEL/drivers/Kconfig" ||
    printf '\nsource "drivers/kernelsu/Kconfig"\n' >> "$KERNEL/drivers/Kconfig"

export PATH="$TOOLCHAIN/$CLANG_REV/bin:$PATH"
export LOCALVERSION=""
export KBUILD_CFLAGS="${KBUILD_CFLAGS:-} -DNT_PROJECT=Asteroids"
KERNEL_VERSION="$(make -s -C "$KERNEL" kernelversion)"
case "$KERNEL_EXPECTED_RELEASE" in
    "$KERNEL_VERSION"-*) ;;
    *)
        echo "Stock release $KERNEL_EXPECTED_RELEASE is not kernel $KERNEL_VERSION; wrong source for $FW" >&2
        exit 1
        ;;
esac
KERNEL_EXPECTED_LOCALVERSION="${KERNEL_EXPECTED_RELEASE#"$KERNEL_VERSION"}"
make -s -C "$KERNEL" O="$OUT" ARCH=arm64 LLVM=1 gki_defconfig
"$KERNEL/scripts/kconfig/merge_config.sh" -m -O "$OUT" "$OUT/.config" \
    "$KERNEL/arch/arm64/configs/vendor/pineapple_GKI.config" \
    "$KERNEL/arch/arm64/configs/vendor/Asteroids.config" \
    "$ROOT/config/kernel.fragment"
make -C "$KERNEL" O="$OUT" ARCH=arm64 LLVM=1 olddefconfig
# Trust this firmware's stock GKI module-signing key so signed system_dlkm
# modules keep sig_ok and may export MODULE_SIG_PROTECT symbols.
"$KERNEL/scripts/config" --file "$OUT/.config" \
    --set-str LOCALVERSION "$KERNEL_EXPECTED_LOCALVERSION" \
    --disable LOCALVERSION_AUTO \
    --set-str SYSTEM_TRUSTED_KEYS "$STOCK_SIGNING_CERT"
make -C "$KERNEL" O="$OUT" ARCH=arm64 LLVM=1 olddefconfig
if ! grep -qx "CONFIG_LOCALVERSION=\"$KERNEL_EXPECTED_LOCALVERSION\"" "$OUT/.config" ||
    ! grep -qx '# CONFIG_LOCALVERSION_AUTO is not set' "$OUT/.config"; then
    echo "Expected stock kernel local version was not retained in .config" >&2
    exit 1
fi
make -s -C "$KERNEL" O="$OUT" ARCH=arm64 LLVM=1 prepare
if ! grep -qx "CONFIG_LOCALVERSION=$KERNEL_EXPECTED_LOCALVERSION" "$OUT/include/config/auto.conf" ||
    grep -qx 'CONFIG_LOCALVERSION_AUTO=y' "$OUT/include/config/auto.conf"; then
    echo "Generated kernel config does not contain the stock local version" >&2
    grep -E '^CONFIG_LOCALVERSION(_AUTO)?=' "$OUT/include/config/auto.conf" >&2 || true
    exit 1
fi

if ! grep -qx 'CONFIG_KSU=y' "$OUT/.config" ||
    ! grep -qx 'CONFIG_KSU_SUSFS=y' "$OUT/.config"; then
    echo "Required built-in SukiSU or SUSFS symbols are missing" >&2
    exit 1
fi
if grep -qx 'CONFIG_QCOM_PANIC_ON_NOTIF_TIMEOUT=y' "$OUT/.config" ||
    grep -qx 'CONFIG_QCOM_PANIC_ON_PDR_NOTIF_TIMEOUT=y' "$OUT/.config" ||
    grep -qx 'CONFIG_QCOM_FORCE_WDOG_BITE_ON_PANIC=y' "$OUT/.config" ||
    grep -qx 'CONFIG_EDAC_QCOM_LLCC_PANIC_ON_UE=y' "$OUT/.config"; then
    echo "Debug panic/watchdog options must remain disabled for stock-compatible diagnostics" >&2
    exit 1
fi
for symbol in \
    CONFIG_REGMAP_QTI_DEBUGFS \
    CONFIG_ARM_QCOM_CPUFREQ_HW \
    CONFIG_QCOM_IOMMU_UTIL \
    CONFIG_PHY_QCOM_UFS \
    CONFIG_REGULATOR_DEBUG_CONTROL \
    CONFIG_REGULATOR_PROXY_CONSUMER \
    CONFIG_QCOM_COMMAND_DB \
    CONFIG_QCOM_CRM \
    CONFIG_QCOM_LLCC_PMU \
    CONFIG_QCOM_CPUCP \
    CONFIG_QTI_SCMI_VENDOR_PROTOCOL \
    CONFIG_QTI_QCOM_SCMI_CLIENT \
    CONFIG_GH_ARM64_DRV \
    CONFIG_QCOM_RPMH \
    CONFIG_QCOM_DEBUG_SYMBOL \
    CONFIG_SPMI_MSM_PMIC_ARB \
    CONFIG_HWSPINLOCK_QCOM \
    CONFIG_GH_DBL \
    CONFIG_GH_MSGQ; do
    if grep -qx "$symbol=y" "$OUT/.config"; then
        echo "$symbol must not be built-in; stock vendor_boot loads the matching module" >&2
        exit 1
    fi
done
grep -qx "CONFIG_SYSTEM_TRUSTED_KEYS=\"$STOCK_SIGNING_CERT\"" "$OUT/.config"
grep -qx 'CONFIG_MODVERSIONS=y' "$OUT/.config"
grep -qx '# CONFIG_TRIM_UNUSED_KSYMS is not set' "$OUT/.config"

KERNEL_RELEASE="$(make -s -C "$KERNEL" O="$OUT" ARCH=arm64 LLVM=1 kernelrelease)"
EXPECTED_RELEASE="$KERNEL_EXPECTED_RELEASE"
if [ "$KERNEL_RELEASE" != "$EXPECTED_RELEASE" ]; then
    echo "Unexpected kernel release: $KERNEL_RELEASE" >&2
    exit 1
fi

make -C "$KERNEL" O="$OUT" ARCH=arm64 LLVM=1 \
    -j"$(nproc)" Image modules

test -s "$OUT/arch/arm64/boot/Image"
test -s "$OUT/Module.symvers"
python3 - "$OUT/arch/arm64/boot/Image" "$STOCK/signing.der" <<'PY'
import sys
image, cert = (open(p, "rb").read() for p in sys.argv[1:])
if cert not in image:
    raise SystemExit("Stock module-signing certificate is not embedded in Image")
PY

OWN_MODULE="$(find "$OUT" -name "*.ko" -print -quit)"
test -n "$OWN_MODULE"
python3 "$ROOT/scripts/abicheck.py" "$OUT/Module.symvers" "$OWN_MODULE" "$STOCK/signing.der" \
    "$STOCK/modules/vendor_boot" "$STOCK/modules/vendor_dlkm" "$STOCK/modules/system_dlkm" |
    tee "$DIST/abicheck.txt"

BOOT="boot-A059-$FW-SukiSU-SUSFS.img"
gzip -9n -c "$OUT/arch/arm64/boot/Image" > "$WORK/Image.gz"
python3 "$ROOT/scripts/mkboot.py" "$STOCK/boot.img" "$WORK/Image.gz" "$DIST/$BOOT"
python3 - "$DIST/$BOOT" "$OUT/arch/arm64/boot/Image" <<'PY'
import gzip, struct, sys
boot, image = (open(p, "rb").read() for p in sys.argv[1:])
ksz = struct.unpack_from("<I", boot, 8)[0]
if gzip.decompress(boot[4096:4096 + ksz]) != image:
    raise SystemExit("boot image kernel does not round-trip to Image")
PY

cp "$OUT/arch/arm64/boot/Image" "$DIST/Image"
cp "$OUT/Module.symvers" "$DIST/Module.symvers"
cp "$OUT/.config" "$DIST/kernel.config"
{
    printf 'firmware=%s\n' "$FW"
    printf 'stock_boot_sha256=%s\n' "$(sha256sum "$STOCK/boot.img" | cut -d' ' -f1)"
    printf 'kernel=%s\n' "$KERNEL_SHA"
    printf 'sukisu=%s\n' "$SUKISU_SHA"
    printf 'sukisu_mode=built-in\n'
    printf 'susfs=%s\n' "$SUSFS_SHA"
    printf 'kernel_release=%s\n' "$KERNEL_RELEASE"
    printf 'kernel_config=gki_defconfig+vendor/pineapple_GKI.config+vendor/Asteroids.config+kernel.fragment\n'
    printf 'trim_unused_ksyms=disabled\n'
    printf 'extra_trusted_key=%s\n' "$(openssl x509 -in "$STOCK_SIGNING_CERT" -noout -fingerprint -sha256 | cut -d= -f2)"
    printf 'clang=%s\n' "$CLANG_REV"
} > "$DIST/source-revisions.txt"
(
    cd "$DIST"
    sha256sum "$BOOT" Image Module.symvers kernel.config source-revisions.txt abicheck.txt > SHA256SUMS
)
