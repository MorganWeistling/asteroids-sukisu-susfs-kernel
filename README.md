# Nothing Phone (3a) — SukiSU + SUSFS kernel

**[English](#english) · [Русский](#русский)**

---

## English

A kernel with **SukiSU Nova (built in)** and **SUSFS** for the **Nothing Phone (3a)**
(A059, codename *Asteroids*). It is built from the official Nothing kernel source.

| | |
|---|---|
| Firmware | **Nothing OS B4.1-260928-1204** (Android 16) **only** |
| Kernel | `6.1.157-android14-11-g82d681c9b06b-ab14634535` (same release string as stock) |
| Root | SukiSU Nova `v3.0.0` (built in, not LKM) |
| Hiding | SUSFS `v2.4.0` |
| Manager | [SukiSU Nova v3.0.0](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/tag/v3.0.0) |

### Status

Tested on a real A059 running B4.1. Android boots fully and all 455 stock
vendor/GKI modules load (the same set as other kernels). Wi-Fi works and SELinux
stays Enforcing. The manager shows **Working · Built-in**.

### Requirements

- An unlocked bootloader.
- **Exactly** firmware B4.1-260928-1204. Do not flash this image on any other build.
- A backup of your current `boot` partition for the active slot.

### Install

1. Download `boot-A059-B4.1-SukiSU-SUSFS.img` from
   [Releases](../../releases) and check it against `SHA256SUMS`.
2. Find the active slot: `fastboot getvar current-slot`.
3. Optionally test it without writing anything:
   `fastboot boot boot-A059-B4.1-SukiSU-SUSFS.img`
4. Flash it to the active slot, for example slot `b`:
   ```
   fastboot flash boot_b boot-A059-B4.1-SukiSU-SUSFS.img
   fastboot reboot
   ```
5. Install the SukiSU Nova v3.0.0 manager. Add the SUSFS / Zygisk modules from the manager if you need them.

`init_boot`, `vendor_boot` and the other slot are not touched.

### Rollback

Flash your backup, or the stock `boot.img` from the B4.1 full firmware:
```
fastboot flash boot_b boot.img
```

### Build

The kernel is built on GitHub Actions (**Actions → Build → Run workflow**) by
[`scripts/build.sh`](scripts/build.sh). The script:

- Checks out pinned commits (see [`config/versions.env`](config/versions.env)):
  - [NothingOSS/android_kernel_msm-6.1_nothing_sm7635](https://github.com/NothingOSS/android_kernel_msm-6.1_nothing_sm7635) `sm7635/b/mr`
  - [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) `builtin`
  - [susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) `gki-android14-6.1`
  - AOSP clang `r487747c`
- Applies the SUSFS patch and links SukiSU into `drivers/kernelsu`.
- Configures the kernel with `gki_defconfig`, Nothing's `pineapple_GKI.config` and
  `Asteroids.config`, and [`config/kernel.fragment`](config/kernel.fragment).
  It keeps the stock release string, so stock modules load unchanged.
- Trusts the stock B4.1 GKI module-signing certificate
  ([`config/stock-b4.1-module-signing.pem`](config/stock-b4.1-module-signing.pem)). The
  signed `system_dlkm` modules are rejected (`exports protected symbol`) without it, and
  Wi-Fi, Bluetooth and the rest of Android then fail to start.

To turn the built `Image` into a boot image, use `magiskboot` (from Magisk or
AnyKernel3). Unpack the stock B4.1 `boot.img`, replace `kernel` with `Image`, and
repack. `magiskboot` gzips the kernel to match stock.

### Disclaimer

You flash this at your own risk. SUSFS and root can affect stability, OTA updates and
some apps. Before any firmware update, flash the stock `boot.img` back.

### Credits

Nothing (kernel source) · SukiSU-Nova / KernelSU (tiann) · simonpunk (SUSFS) ·
topjohnwu (magiskboot). The kernel is GPL-2.0. All source used for the binary is
linked above at pinned commits.

---

## Русский

Ядро со **встроенным SukiSU Nova** и **SUSFS** для **Nothing Phone (3a)**
(A059, кодовое имя *Asteroids*). Собрано из официальных исходников Nothing.

| | |
|---|---|
| Прошивка | **только Nothing OS B4.1-260928-1204** (Android 16) |
| Ядро | `6.1.157-android14-11-g82d681c9b06b-ab14634535` (та же версия, что у стокового) |
| Root | SukiSU Nova `v3.0.0` (встроен в ядро, не LKM) |
| Скрытие | SUSFS `v2.4.0` |
| Менеджер | [SukiSU Nova v3.0.0](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/tag/v3.0.0) |

### Статус

Проверено на живом A059 с прошивкой B4.1. Android загружается полностью, грузятся
все 455 стоковых модулей (как на других ядрах). Wi‑Fi работает, SELinux остаётся
в режиме Enforcing. Менеджер показывает **«Работает · Built-in»**.

### Требования

- Разблокированный загрузчик.
- Прошивка **строго** B4.1-260928-1204. На другие сборки не шить.
- Бэкап текущего раздела `boot` активного слота.

### Установка

1. Скачай `boot-A059-B4.1-SukiSU-SUSFS.img` из [Releases](../../releases) и сверь с `SHA256SUMS`.
2. Узнай активный слот: `fastboot getvar current-slot`.
3. Можно сначала проверить без записи на телефон:
   `fastboot boot boot-A059-B4.1-SukiSU-SUSFS.img`
4. Прошей в активный слот, например `b`:
   ```
   fastboot flash boot_b boot-A059-B4.1-SukiSU-SUSFS.img
   fastboot reboot
   ```
5. Установи менеджер SukiSU Nova v3.0.0. Модули SUSFS и Zygisk ставь через менеджер, если они нужны.

`init_boot`, `vendor_boot` и второй слот не затрагиваются.

### Откат

Прошей свой бэкап или стоковый `boot.img` из полной прошивки B4.1:
```
fastboot flash boot_b boot.img
```

### Сборка

Ядро собирается в GitHub Actions (**Actions → Build → Run workflow**) скриптом
[`scripts/build.sh`](scripts/build.sh). Скрипт делает следующее:

- Берёт исходники на зафиксированных коммитах ([`config/versions.env`](config/versions.env)).
- Применяет патч SUSFS и подключает SukiSU.
- Собирает конфиг из `gki_defconfig`, вендорных фрагментов Nothing и
  [`config/kernel.fragment`](config/kernel.fragment). Версия ядра остаётся стоковой.
- Встраивает в ядро стоковый сертификат подписи модулей B4.1. Без него подписанные
  модули `system_dlkm` отклоняются (`exports protected symbol`), и тогда не поднимаются
  Wi‑Fi, Bluetooth и остальной Android.

Чтобы получить из собранного `Image` boot-образ, распакуй стоковый `boot.img` B4.1
через `magiskboot`, замени `kernel` на `Image` и запакуй обратно.

### Отказ от ответственности

Всё, что ты прошиваешь, делаешь на свой риск. Перед обновлением прошивки верни
стоковый `boot.img`.

### Благодарности

Nothing · SukiSU-Nova / KernelSU · simonpunk (SUSFS) · topjohnwu (magiskboot).
Ядро распространяется под GPL-2.0, все исходники указаны выше.
