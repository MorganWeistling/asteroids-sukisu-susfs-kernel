#!/usr/bin/env bash
# usage: fetch_stock.sh FIRMWARE OUTDIR
# Downloads the stock Asteroids firmware from nothing_archive and extracts the
# stock boot.img, kernel release, module-signing cert and all stock modules.
set -euo pipefail

FW="$1"
OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
TAG="Asteroids_$FW"
DL="$OUT/download"
mkdir -p "$DL" "$OUT/modules/vendor_boot" "$OUT/modules/vendor_dlkm" "$OUT/modules/system_dlkm"

gh release download "$TAG" -R spike0en/nothing_archive -D "$DL" \
    -p "$TAG-image-boot.7z" -p "$TAG-image-logical.7z.*" -p "$TAG-hash.sha256"

7z x -y -bso0 -bsp0 -o"$OUT" "$DL/$TAG-image-boot.7z" boot.img vendor_boot.img
7z x -y -bso0 -bsp0 -o"$DL" "$DL/$TAG-image-logical.7z.001" vendor_dlkm.img system_dlkm.img
rm -f "$DL"/*.7z*

for img in "$OUT/boot.img" "$OUT/vendor_boot.img" "$DL/vendor_dlkm.img" "$DL/system_dlkm.img"; do
    want="$(awk -v n="$(basename "$img")" '{f = $2; sub(/^\*/, "", f); sub(/^\.\//, "", f)} f == n {print $1}' "$DL/$TAG-hash.sha256")"
    [ -n "$want" ] || { echo "No published hash for $(basename "$img") in $TAG-hash.sha256" >&2; exit 1; }
    echo "$want  $img" | sha256sum -c -
done

python3 "$HERE/stockinfo.py" boot "$OUT/boot.img" "$OUT"

python3 "$HERE/stockinfo.py" vendor-ramdisk "$OUT/vendor_boot.img" "$DL/vendor_ramdisk"
mkdir -p "$DL/vr"
case "$(head -c4 "$DL/vendor_ramdisk" | od -An -tx1 | tr -d ' ')" in
    02214c18|04224d18) lz4 -dc "$DL/vendor_ramdisk" > "$DL/vendor_ramdisk.cpio" ;;
    1f8b*) gzip -dc "$DL/vendor_ramdisk" > "$DL/vendor_ramdisk.cpio" ;;
    *) echo "unknown vendor ramdisk compression" >&2; exit 1 ;;
esac
(cd "$DL/vr" && cpio -idm --quiet < "$DL/vendor_ramdisk.cpio")
cp "$DL"/vr/lib/modules/*.ko "$OUT/modules/vendor_boot/"

fsck.erofs --extract="$DL/vendor_dlkm" "$DL/vendor_dlkm.img"
fsck.erofs --extract="$DL/system_dlkm" "$DL/system_dlkm.img"
find "$DL/vendor_dlkm" -name '*.ko' -exec cp {} "$OUT/modules/vendor_dlkm/" \;
(cd "$DL/system_dlkm" && find . -name '*.ko' -exec cp --parents {} "$OUT/modules/system_dlkm/" \;)
rm -rf "$DL"

for d in vendor_boot vendor_dlkm system_dlkm; do
    printf '%s: %s modules\n' "$d" "$(find "$OUT/modules/$d" -name '*.ko' | wc -l)"
done
