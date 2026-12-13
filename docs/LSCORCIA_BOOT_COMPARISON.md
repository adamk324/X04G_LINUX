# How lscorcia boots the X04G, and how we differ

Read on 2026-12-13. Markers: **[SRC]** source/config, **[DOC]** upstream docs,
**[HW]** tested on our clock, **[?]** unverified.

Sources:

- Device package: `lscorcia/pmaports`, branch `mt8167`,
  `device/testing/device-xiaomi-x04g/` (pmaports moved to
  <https://gitlab.nura.eco/nura/pmaports>; the old `postmarketOS/pmaports`
  URL redirects there).
- Kernel config gist: `58c575a5d11657e17abca21950749c59`
  <https://gist.github.com/lscorcia/58c575a5d11657e17abca21950749c59>; a copy is in
  `configs/reference/lscorcia-pmos-mt8167-7.3.0-rc5.config`.
- pmaports MRs `!8525` / `!8526` (initramfs splash fixes, tested by him on the X04G).
- Kernel tree: `lscorcia/linux` `x04g-7.4-rc6` (DTS and drivers).

## 1. Boot path

From `deviceinfo` [SRC]:

| Setting | Value | Meaning |
|---|---|---|
| `deviceinfo_generate_bootimg` | true | boot-deploy makes an Android boot image |
| `deviceinfo_header_version` | 0 | **boot image header v0** |
| `deviceinfo_bootimg_custom_args` | `--header_version 0 --os_version 10.0.0 --os_patch_level 2021-06` | same, plus fields LK wants |
| `deviceinfo_append_dtb` | true | DTB appended to the kernel payload, no v2 DTB section |
| `deviceinfo_flash_offset_base` | `0x40078000` | base; all offsets are relative to it |
| `deviceinfo_flash_offset_kernel` | `0x00008000` | -> kernel at **0x40080000** |
| `deviceinfo_flash_offset_ramdisk` | `0x14f88000` | -> ramdisk at **0x55000000** |
| `deviceinfo_flash_offset_tags` | `0x13f88000` | -> tags at **0x54000000** |
| `deviceinfo_flash_offset_dtb` | `0x13f88000` | -> DTB at **0x54000000** |
| `deviceinfo_flash_offset_second` | `0x00e88000` | -> second at **0x40f00000** |
| `deviceinfo_flash_pagesize` | 2048 | |
| `deviceinfo_flash_method` | mtkclient | flashes `boot` (and handles dtbo/vbmeta) |
| `deviceinfo_initfs_compression` | `lzma:best` | pmOS initramfs |

`00-kernel-cmdline.conf` contains exactly [SRC]:

```
bootopt=64S3,32N2,64N2
```

So he uses **LK's native 64-bit path** (64N2), the same path that runs our kernel
[HW]. He does **not** use the zimage64 shim.

The root filesystem is not on eMMC: `postmarketos-mkinitfs-hook-netboot` fetches it
over USB (NBD; `PMOS_BOOT`/`PMOS_ROOT` are commented out in his cmdline file but the
hook is the documented method). MRs `!8525`/`!8526` are only splash-function fixes
for that initramfs path.

## 2. Kernel command line

`kernel-cmdline.conf` [SRC]:

```
buildvariant=user
console=tty0
root=/dev/ram0
-splash
-quiet
loglevel=9
```

`clk_ignore_unused`, `pd_ignore_unused`, `regulator_ignore_unused`,
`cpufreq.default_governor=performance` and `cpuidle.off=1` are present but
**commented out**. The DTS adds [SRC]:

```
console=tty0 console=ttyS0,921600n1 earlycon=uart8250,mmio32,0x11005000 fbcon=rotate:3
```

His console is therefore the panel (`tty0`) and **UART** (`ttyS0`, 921600).
There is no USB-serial console in his setup.

## 3. Initramfs

- postmarketOS `mkinitfs`, compressed `lzma:best`.
- `modules-initfs` lists only **`edt-ft5x06`** (touch) [SRC].
- Netboot hook for the USB rootfs; splash fixes from the two MRs.
- No USB serial gadget (`CONFIG_USB_G_SERIAL` is not set in his config).

Our initramfs is a busybox diagnostic initramfs with USB ACM+NCM, a serial
console and a stage log; it never mounts eMMC.

## 4. Kernel config

His config is a complete pmOS config for Linux 7.3.0-rc5, built with clang 23
(52-bit VA, LPA2, 5-level page tables). Our builds use gcc 13 on arm64 defconfig +
`configs/x04g.config`.

A full symbol diff of our built config against his gist shows 2615 differing
symbols, mostly because arm64 defconfig enables many drivers as built-in that he
leaves out or builds as modules. Boot-relevant differences:

| Symbol | Ours | His | Note |
|---|---|---|---|
| `CONFIG_OPTEE` | **y** | **n** | only strong boot-relevant difference |
| `CONFIG_TEE` | y | y | same |
| `CONFIG_ARM_SMMU` / `_V3` | n | y | MT8167 uses MTK IOMMU; not boot-critical |
| `CONFIG_MTD` | n | y | not used by the boot path |
| `CONFIG_USB_G_SERIAL` | **y** | **n** | our only kernel console; he uses UART |
| `CONFIG_REGULATOR_MT6397` | y | n | he loads PMIC modules from the rootfs |
| `CONFIG_PINCTRL_MT8167` | y | n | both have `PINCTRL_MTK_PARIS` + `MT8516_PARIS` |
| `CONFIG_USB_CONFIGFS_F_HID` | n | y | not needed for us |
| `CONFIG_EXTCON_GPIO` | n | y | he has the GPIO extcon driver |
| `CONFIG_ZRAM` / `ZSMALLOC` / `PSI` | y | n | low-RAM extras |
| `CONFIG_PSTORE_PMSG` / `PSTORE_COMPRESS` | y | n | ramoops extras |
| `CONFIG_ARM_PMU` | y | y | same - but see below |

Everything in the earlier suspect list (eFuse, HW RNG, thermal, DEVAPC,
DRM/DSI, watchdog, IOMMU/SMI/CMDQ/MMSYS, pwrap, PM domains, MUSB, TPHY) is enabled
in **both** configs.

## 5. Summary of all differences

| Item | lscorcia | ours |
|---|---|---|
| Boot mode | LK native 64N2 | LK native 64N2 (same) |
| Boot image header | v0, appended DTB | v2, DTB section |
| Kernel/ramdisk/tags | 0x40080000 / 0x55000000 / 0x54000000 | same |
| Page size | 2048 | 2048 |
| Console | `tty0` + UART `ttyS0` | `tty0` + USB `ttyGS0` |
| Extra cmdline | `root=/dev/ram0 -splash -quiet loglevel=9 buildvariant=user` | `loglevel=7 panic=10 clk_ignore_unused pd_ignore_unused` |
| Initramfs | pmOS mkinitfs, LZMA, netboot, touch module | busybox diag initramfs, gzip, USB ACM/NCM |
| Rootfs | pmOS (Alpine) over USB NBD | RAM initramfs |
| Kernel | his x04g branch, clang 23 | pinned 7.3 x04g, gcc 13 |
| Kernel config | gist (OPTEE off) | gist-derived fragment (OPTEE on) |
| Flashing | mtkclient to eMMC | `fastboot boot` only |

## 6. Reproducing it with RAM boot only

What we can reproduce: his kernel config, his cmdline (plus a USB console so we
can see anything), his boot header (v0 + appended DTB) and his kernel address.
What we cannot reproduce locally: his pmOS initramfs/rootfs (needs pmbootstrap or
a Linux rootfs build) and UART.

Plan:

1. CI build of the pinned kernel with his gist as the config (`work/pmos-config`
   branch, workflow run `49173686952`).
2. Generate a v0 RAM-boot image from that artifact:
   `mk-ckpt-image.ps1 -HeaderVersion 0`, `bootopt=64S3,32N2,64N2`, his cmdline
   plus `console=ttyGS0,115200` (the one deliberate addition), checkpoint trace
   enabled.
3. Boot with `fastboot boot`, watch USB and the panel, compare with our build.
4. If his config boots further, bisect the config difference (OPTEE first).

Results go into `STATUS.md` when the build finishes.
