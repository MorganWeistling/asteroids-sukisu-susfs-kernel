#!/usr/bin/env bash
# Safe installer: Nothing Phone (3a) SukiSU + SUSFS kernel (Linux / macOS).
# Test-boots the matching image first and flashes only if Android fully booted.
set -euo pipefail
cd "$(dirname "$0")"

fail() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
command -v adb >/dev/null || fail "adb not found (install Android platform-tools)"
command -v fastboot >/dev/null || fail "fastboot not found (install Android platform-tools)"
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
prop() { adb shell getprop "$1" | tr -d '\r'; }
wait_adb() { local t=$(( $(date +%s) + $1 )); while [ "$(date +%s)" -lt $t ]; do [ "$(adb get-state 2>/dev/null)" = device ] && return 0; sleep 2; done; return 1; }
wait_booted() { local t=$(( $(date +%s) + $1 )); while [ "$(date +%s)" -lt $t ]; do [ "$(prop sys.boot_completed 2>/dev/null)" = 1 ] && return 0; sleep 3; done; return 1; }
wait_fastboot() { local t=$(( $(date +%s) + $1 )); while [ "$(date +%s)" -lt $t ]; do fastboot devices | grep -q fastboot && return 0; sleep 2; done; return 1; }
fbvar() { fastboot getvar "$1" 2>&1 | sed -n "s/^$1:[[:space:]]*//p" | head -1; }
nmods() { adb shell cat /proc/modules | grep -c . || true; }

echo "== Nothing Phone (3a) SukiSU + SUSFS safe installer =="
[ "$(adb devices | grep -c $'\tdevice$')" = 1 ] || fail "Expected exactly one authorized adb device"
[ "$(prop ro.product.device)" = Asteroids ] || fail "This is not a Nothing Phone (3a)"
fw="$(prop ro.build.display.id)"
img="boot-A059-$fw-SukiSU-SUSFS.img"
echo "Firmware: $fw"
[ -f "$img" ] || fail "No image for firmware $fw here. Download $img from the release page."
[ -f SHA256SUMS ] || fail "SHA256SUMS not found next to the image"
want="$(grep -E "[ *]$img\$" SHA256SUMS | cut -d' ' -f1 | head -1)"
[ -n "$want" ] && [ "$want" = "$(sha256 "$img")" ] || fail "$img checksum mismatch; download it again"
echo "Checksum OK."
old_mods="$(nmods)"
echo "Modules loaded on the current kernel: $old_mods"

echo; echo "Step 1/2: TEST boot (nothing is written to the phone)..."
adb reboot bootloader
wait_fastboot 90 || fail "Phone did not enter fastboot mode"
[ "$(fbvar unlocked)" = yes ] || fail "Bootloader is locked"
slot="$(fbvar current-slot)"
case "$slot" in a|b) ;; *) fail "Could not read the active slot" ;; esac
if ! fastboot boot "$img"; then fastboot reboot || true; fail "fastboot boot failed; nothing was written"; fi

problem=""
if wait_adb 300 && wait_booted 300; then
    sleep 10
    klog="$(adb logcat -b kernel -d)"
    new_mods="$(nmods)"
    if ! grep -q 'susfs is initialized' <<<"$klog"; then problem="the test boot did not run the SukiSU/SUSFS kernel"
    elif grep -qE 'exports protected symbol|disagrees about version' <<<"$klog"; then problem="some stock modules were rejected"
    elif [ "$new_mods" -lt "$old_mods" ]; then problem="only $new_mods modules loaded (current kernel: $old_mods)"
    else echo "Test boot OK: Android booted, $new_mods modules loaded, SukiSU + SUSFS running."; fi
else
    problem="Android did not finish booting on the new kernel"
fi
if [ -n "$problem" ]; then
    adb reboot || true
    fail "$problem. NOTHING WAS WRITTEN; the phone restarts on its old kernel (hold Power+Vol Down if stuck)."
fi

echo
read -r -p "Step 2/2: flash it permanently to boot_$slot? Type YES: " answer
if [ "$answer" != YES ]; then adb reboot; echo "Cancelled. Nothing was written."; exit 0; fi
adb reboot bootloader
wait_fastboot 90 || fail "Phone did not enter fastboot mode; nothing was written"
fastboot flash "boot_$slot" "$img"
fastboot reboot
if wait_adb 300 && wait_booted 300; then
    echo "DONE. Kernel installed to boot_$slot. Install the SukiSU Nova manager app."
else
    echo "Flashed, but boot completion not reported yet. To roll back, flash the stock boot.img of $fw to boot_$slot."
fi
