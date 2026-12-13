# Comparison with lscorcia's upstream X04G work

Checked 2026-12-13 against `lscorcia/linux` branch `x04g-7.4-rc6`
(HEAD `cd9397cb993a`, 2026-12-07) and the pmOS kernel config gist
`58c575a5d11657e17abca21950749c59` ("Experimenting with Xiaomi Smart Clock X04G and
postmarketos", `config-postmarketos-mediatek-mt8167.aarch64`, Linux 7.3.0-rc5,
<https://gist.github.com/lscorcia/58c575a5d11657e17abca21950749c59>). A copy is in
`configs/reference/lscorcia-pmos-mt8167-7.3.0-rc5.config`.

## Device tree

`x04g-7.3` (our pinned base) vs `x04g-7.4-rc6`: **one hunk**, the removal of the
`&rdma0_out` / `&dsi_in` endpoint links. Nothing boot-relevant changed.

The framebuffer node is identical in both:

```
framebuffer@7f1c0000 { compatible = "simple-framebuffer";
  reg = <0 0x7f1c0000 0 (800*480*4)>; width = 480; height = 800;
  stride = 1920; format = "a8r8g8b8"; };
fbcon=rotate:3
```

The stock firmware's `atag,videolfb` on our unit reports the framebuffer at
`0x7f2c0000` (7 MiB VRAM, video-mode LCM), so patch 0003 corrects the DTS address;
the upstream value is quoted above for reference.

## Kernel config

Our `configs/x04g.config` was derived from that gist. Differences that matter:

| Symbol | Ours | pmOS gist | Note |
|---|---|---|---|
| `CONFIG_OPTEE` | y | **n** | only strong boot-relevant difference; OP-TEE node exists in the DTS |
| `CONFIG_TEE` | y | y | same |
| `CONFIG_ARM_SMMU` | n | y | MT8167 uses the MTK IOMMU, not ARM SMMU |
| `CONFIG_MTD` | n | y | not used by the X04G boot path |
| `CONFIG_SOUND`/`CONFIG_SND` | y | m | audio not needed for bring-up |
| `CONFIG_INPUT_EVDEV` | y | m | touch later |
| `CONFIG_ZRAM`/`CONFIG_ZSMALLOC`/`CONFIG_PSI` | y | n/absent | low-RAM extras |
| `CONFIG_PSTORE_PMSG` | y | n | ramoops extra |
| `CONFIG_USB_G_SERIAL` | y | n | our USB kernel console (pmOS uses UART) |

Everything else in the suspect list (eFuse, HW RNG, thermal, DEVAPC, DRM/DSI,
watchdog, IOMMU/SMI/CMDQ/MMSYS, pwrap, PM domains, MUSB, TPHY) is enabled in
both configs.

pmaports MRs `!8525`/`!8526` (pmaports moved to `gitlab.nura.eco/nura/pmaports`)
are initramfs fixes, not device/kernel changes:
`!8525` main/postmarketos-initramfs: fix leftover pbsplash call in debug_shell,
`!8526` main/postmarketos-mkinitfs-hook-netboot: update show_splash calls for plymouth
(both by lscorcia, tested on the X04G). The gist contains the kernel config, so the
comparison above is complete for the kernel.
