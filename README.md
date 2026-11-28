# Nothing Phone (3a) — SukiSU + SUSFS kernel (Android 16)

**[English](#english) · [Русский](#русский)**

---

## English

A kernel with **SukiSU Nova (built in)** and **SUSFS** for the **Nothing Phone (3a)**
(A059, *Asteroids*). Every **Android 16 (Nothing OS 4.x)** firmware gets its own build,
compiled from the exact kernel source Nothing published for that firmware.

| | |
|---|---|
| Firmware | B4.1-260928-1204 · B4.1-260810-1153 · B4.1-260618-1048 · B4.1-260414-1749 · B4.0-260225-1824 · B4.0-251229-2335 |
| Not supported | B4.0-251021 / 251027 / 251118 (kernel 6.1.118: no matching source published) · Android 15 (V3.x) · Android 17 (C5.x) |
| Root | SukiSU Nova `v3.0.0` (built in, not LKM) |
| Hiding | SUSFS `v2.4.0` |
| Manager | [SukiSU Nova v3.0.0](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/tag/v3.0.0) |

### How bootloops are prevented

1. **One image per firmware.** Each image uses its own firmware's kernel source,
   kernel release string and module-signing key, and is repacked into that
   firmware's stock `boot.img`.
2. **CI checks every stock module.** The build fails if any stock module of that
   firmware (`vendor_boot`, `vendor_dlkm`, `system_dlkm`) would fail to load: a
   duplicate export, a CRC mismatch, an unresolved symbol, a wrong release string,
   or an untrusted signature. A firmware that does not pass gets no image.
3. **The installer test-boots first.** `flash.bat` / `flash.sh` reads your firmware
   over adb and picks the matching image. It boots that image **once without writing
   anything** (`fastboot boot`) and flashes it only if Android finished booting,
   SukiSU/SUSFS are running, and no stock module was lost. If the test fails, the
   phone reboots into its old kernel and nothing is changed.

### Install (recommended: safe installer)

Requirements: an unlocked bootloader, USB debugging enabled, and
[platform-tools](https://developer.android.com/tools/releases/platform-tools)
(`adb` and `fastboot`).

1. From [Releases](../../releases), download `installer.zip`, `SHA256SUMS`, and **the
   image for your firmware**: `boot-A059-<firmware>-SukiSU-SUSFS.img`.
   Your firmware is shown under *Settings → About phone → Nothing OS version*,
   or by `adb shell getprop ro.build.display.id`.
2. Put everything in one folder (together with `adb`/`fastboot`, or have them on PATH).
3. Run `flash.bat` on Windows, or `bash flash.sh` on Linux/macOS, and follow the prompts.
4. Install the SukiSU Nova v3.0.0 manager.

Manual install, at your own risk: `fastboot boot <image>` first, then
`fastboot flash boot_<active slot> <image>` only if the test boot worked.

**After an OTA update** the kernel is replaced by stock. Run the installer again with
the image for the new firmware.

### Rollback

Flash the stock `boot.img` of your firmware, from
[nothing_archive](https://github.com/spike0en/nothing_archive) `…-image-boot.7z`:
`fastboot flash boot_<slot> boot.img`.

### Build

GitHub Actions → **Build** → Run workflow (`all`, or one firmware). For each entry in
[`config/firmwares.list`](config/firmwares.list), [`scripts/build.sh`](scripts/build.sh)
does the following:

- Downloads the stock firmware from nothing_archive and takes its kernel release,
  module-signing certificate and all stock modules from it
  ([`fetch_stock.sh`](scripts/fetch_stock.sh), [`stockinfo.py`](scripts/stockinfo.py)).
- Builds the [NothingOSS kernel](https://github.com/NothingOSS/android_kernel_msm-6.1_nothing_sm7635)
  at that firmware's commit, with [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova)
  and [SUSFS](https://gitlab.com/simonpunk/susfs4ksu) (pins in [`config/versions.env`](config/versions.env)).
- Trusts the stock module-signing key. Without it, `MODULE_SIG_PROTECT` rejects the
  signed `system_dlkm` modules, and Wi-Fi, Bluetooth and the rest of Android fail to start.
- Runs [`abicheck.py`](scripts/abicheck.py) against every stock module, then repacks the
  stock `boot.img` with [`mkboot.py`](scripts/mkboot.py). The output is byte-identical
  to a `magiskboot` repack.

### Disclaimer / Credits

You flash this at your own risk. Nothing (kernel source) · SukiSU-Nova / KernelSU ·
simonpunk (SUSFS) · topjohnwu (magiskboot) · spike0en (nothing_archive). The kernel
is GPL-2.0.

---

## Русский

Ядро со **встроенным SukiSU Nova** и **SUSFS** для **Nothing Phone (3a)** (A059, *Asteroids*).
Под **каждую прошивку Android 16 (Nothing OS 4.x)** собирается отдельный образ из
точных исходников ядра, которые Nothing выложил для этой прошивки.

**Поддерживаются:** B4.1-260928-1204, B4.1-260810-1153, B4.1-260618-1048, B4.1-260414-1749,
B4.0-260225-1824, B4.0-251229-2335.
**Не поддерживаются:** B4.0-251021, 251027 и 251118 (ядро 6.1.118, исходники которого Nothing
не выложил), а также Android 15 (V3.x) и Android 17 (C5.x).

### Как исключается бутлуп

1. **Свой образ под каждую прошивку.** Образ собран из исходников ядра своей прошивки,
   с её версией ядра и её ключом подписи модулей, и упакован в её стоковый `boot.img`.
2. **CI проверяет все стоковые модули.** Сборка падает, если хотя бы один стоковый
   модуль прошивки (`vendor_boot`, `vendor_dlkm`, `system_dlkm`) не загрузился бы:
   дубль экспорта, несовпадение CRC, неразрешённый символ, неверная версия ядра или
   недоверенная подпись. Если прошивка не прошла проверку, образа для неё нет.
3. **Установщик сначала делает пробную загрузку.** `flash.bat` / `flash.sh` через adb
   определяет прошивку и берёт нужный образ. Затем один раз грузит его **без записи на
   телефон** (`fastboot boot`). Прошивает, только если Android загрузился полностью,
   SukiSU/SUSFS работают и ни один стоковый модуль не потерян. Если проверка не прошла,
   телефон перезагружается на старое ядро, ничего не изменено.

### Установка (рекомендуется безопасный установщик)

Нужно: разблокированный загрузчик, включённая отладка по USB,
[platform-tools](https://developer.android.com/tools/releases/platform-tools) (`adb`, `fastboot`).

1. Скачай из [Releases](../../releases) `installer.zip`, `SHA256SUMS` и **образ для своей прошивки**
   `boot-A059-<прошивка>-SukiSU-SUSFS.img`. Версия прошивки указана в разделе
   *Настройки → О телефоне → Nothing OS*, или её выведет `adb shell getprop ro.build.display.id`.
2. Положи всё в одну папку (вместе с `adb`/`fastboot`, или они должны быть в PATH).
3. Запусти `flash.bat` в Windows или `bash flash.sh` в Linux/macOS и следуй подсказкам.
4. Установи менеджер SukiSU Nova v3.0.0.

**После OTA-обновления** ядро заменится на стоковое. Запусти установщик ещё раз с образом
для новой прошивки.

### Откат

Прошей стоковый `boot.img` своей прошивки из
[nothing_archive](https://github.com/spike0en/nothing_archive) (`…-image-boot.7z`):
`fastboot flash boot_<слот> boot.img`.

Всё, что ты прошиваешь, делаешь на свой риск. Ядро распространяется под GPL-2.0.
