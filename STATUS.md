# STATUS

Updated: 2026-12-14

- **Last result (hardware):** all kernel variants so far hang in level 6 with no USB and a
  ~63 s watchdog reset. Adaptive bisection: `armv8_pmu_driver_init` (#492), then with
  `CONFIG_ARM_PMU=n` `inet6_init` (#503) - the point moves with the config, suggesting a
  time-dependent failure (IRQ storm / RCU / memory) rather than one driver.
  lscorcia's pmOS config hangs the same way; the unpatched 512 MiB DTB too; `maxcpus=1`
  panics (reset ~13 s) instead of hanging.
- **Display breakthrough:** stock Android over ADB (read-only) shows
  `atag,videolfb` = **0x7f2c0000**, 7 MiB VRAM, LCM `gc9503w_wvga_dsi_vdo_ctc`
  (video mode). The DTS's 0x7f1c0000 was wrong. Patch 0003 corrects it and patch 0002 now
  draws the checkpoint trace there.
- **Next step:** rebuild with the corrected framebuffer address, then boot the early
  checkpoint image (`C5` + hold) and the trace image. If the numbers appear, the hang can be
  read from a photo instead of bisected blindly.
- **USB:** never enumerated in any Linux boot; MUSB/gadget/PHY probe fails silently.
- **Backups:** two identical stock `boot.img` copies (SHA-256 `CADD9BC1…`). No full verified
  eMMC backup yet.
- **Safety:** only `fastboot boot` used. Nothing written to the clock.
