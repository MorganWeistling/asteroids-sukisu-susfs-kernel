#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/work"
DIST="$ROOT/dist"
CHECKOUT="$WORK/checkout"
KERNEL="$WORK/Nothing-kernel"
TOOLCHAIN="$CHECKOUT/prebuilts/clang/host/linux-x86"
SUKISU="$WORK/SukiSU-Nova"
SUSFS="$WORK/susfs4ksu"
OUT="$WORK/out"

# shellcheck disable=SC1091
source "$ROOT/config/versions.env"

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
if ! patch -d "$KERNEL" --batch --forward -p1 < "$SUSFS_PATCH"; then
    reject="$KERNEL/fs/namespace.c.rej"
    rejects="$(find "$KERNEL" -name '*.rej' -print)"
    if [ "$rejects" != "$reject" ] ||
        ! grep -q '^@@ -32,11 +32,21 @@' "$reject"; then
        echo "Unexpected SUSFS patch rejects:" >&2
        printf '%s\n' "$rejects" >&2
        exit 1
    fi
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
    rm "$reject"
fi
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
make -s -C "$KERNEL" O="$OUT" ARCH=arm64 LLVM=1 gki_defconfig
"$KERNEL/scripts/kconfig/merge_config.sh" -m -O "$OUT" "$OUT/.config" \
    "$KERNEL/arch/arm64/configs/vendor/pineapple_GKI.config" \
    "$KERNEL/arch/arm64/configs/vendor/Asteroids.config" \
    "$ROOT/config/kernel.fragment"
make -C "$KERNEL" O="$OUT" ARCH=arm64 LLVM=1 olddefconfig
# Trust the stock B4.1 GKI module-signing key so signed system_dlkm modules
# keep sig_ok and may export MODULE_SIG_PROTECT symbols.
STOCK_SIGNING_CERT="$ROOT/config/stock-b4.1-module-signing.pem"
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
        echo "$symbol must not be built-in; B4.1 vendor_boot loads the matching module" >&2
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
openssl x509 -in "$STOCK_SIGNING_CERT" -outform DER -out "$WORK/stock-signing.der"
python3 - "$OUT/arch/arm64/boot/Image" "$WORK/stock-signing.der" <<'PY'
import sys
image, cert = (open(p, "rb").read() for p in sys.argv[1:])
if cert not in image:
    raise SystemExit("Stock module-signing certificate is not embedded in Image")
PY
cp "$OUT/arch/arm64/boot/Image" "$DIST/Image"
cp "$OUT/Module.symvers" "$DIST/Module.symvers"
cp "$OUT/.config" "$DIST/kernel.config"
{
    printf 'kernel=%s\n' "$KERNEL_SHA"
    printf 'sukisu=%s\n' "$SUKISU_SHA"
    printf 'sukisu_mode=built-in\n'
    printf 'susfs=%s\n' "$SUSFS_SHA"
    printf 'kernel_release=%s\n' "$KERNEL_RELEASE"
    printf 'kernel_config=gki_defconfig+vendor/pineapple_GKI.config+vendor/Asteroids.config+kernel.fragment\n'
    printf 'trim_unused_ksyms=disabled\n'
    printf 'extra_trusted_key=stock-b4.1-module-signing.pem\n'
    printf 'clang=%s\n' "$CLANG_REV"
} > "$DIST/source-revisions.txt"
(
    cd "$DIST"
    sha256sum Image Module.symvers kernel.config source-revisions.txt > SHA256SUMS
)
