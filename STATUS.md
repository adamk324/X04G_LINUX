# STATUS

Updated: 2026-12-13

- **Last result:** previous attempt reviewed; hang confirmed to be in initcall level 6/7.
  Phase 1A code pushed to `dev/bringup-20261213`: panel checkpoint trace, early watchdog
  kick, initcall map in CI, Windows-native checkpoint image builder (self-tested against
  the stock boot.img backup).
- **Running:** GitHub Actions kernel build for that branch (artifact = kernel + DTB +
  initramfs + initcall map).
- **Next step:** download the artifact, generate the early framebuffer test image
  (`C5`, draw + hold) and the trace image, then one filmed boot on the clock.
- **Hardware:** not touched this session. Nothing written to the clock.
