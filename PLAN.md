# PLAN.md - X04G bring-up, second attempt

Status: **draft for your review**. Nothing has been built, flashed or pushed yet.
Evidence markers: **[HW]** tested on the clock · **[EMU]** emulator · **[SRC]** read in source ·
**[DOC]** community/old docs · **[?]** guessed / unverified.

## 0. What I verified before writing this

I read this repo's `docs/`, `CHANGELOG.md` and `git log`, plus the current upstream
`lscorcia/linux` branch `x04g-7.4-rc6` (HEAD `cd9397c`, 2026-12-07).

Confirmed working state from the previous attempt:

| Fact | Evidence |
|---|---|
| Bootloader unlocked, `fastboot boot` accepted | [HW] |
| LK's native 64-bit path (`bootopt=...,64N2`) really starts our kernel | [HW] C00-C22 checkpoint resets |
| Kernel gets through early setup, SMP and initcall levels 0-5 | [HW] |
| Hang is in initcall level 6 (device) or 7 (late) | [HW] C24/C25 hit the ~62 s watchdog |
| zimage64's `smc 0x82000200` does **not** switch to AArch64 on this firmware | [HW] P3, T7 |
| USB never enumerated, screen never showed kernel output | [HW] |

Stale documents I will correct (not delete history):

- `README.md` says "Nothing has been tested on hardware yet" - false.
- `docs/DEVELOPMENT_STATUS.md` stops at "first boot ready to test".
- `docs/KNOWN_ISSUES.md` #11 still recommends the zimage64 route - the native 64N2 path
  is the one that runs our kernel, and you asked not to go back to the shim.
- `docs/BOOT_ARCHITECTURE.md` "Boot mode decision" says the same stale thing.
- `docs/FIRST_BOOT.md` concludes the kernel "most likely never executes" on the native path;
  the checkpoint results afterwards disproved that.

## 1. Constraints

- Windows PC, no WSL/Linux toolchain installed, so kernel builds run in GitHub Actions
  (`ubuntu-24.04`, workflow already in the repo). `gh` is installed and authenticated.
- Platform tools already exist at `F:\platform-tools-latest-windows\platform-tools`.
- No UART. All feedback over USB and/or the panel.
- Only `fastboot boot` (RAM boot, writes nothing) until Linux boots reliably.
- The clock is not connected right now; hardware steps wait until you plug it in.

## 2. Phase 1A - repair the debug tooling (build only, no device)

1. **Fix checkpoint patch `patches/kernel/0002`:**
   - Default `reset_at = 0xFFFFFFFF`. Right now the default is `0`, and the first level-0
     initcall has checkpoint number `0`, so a normal kernel resets itself. This is exactly why
     the last CI run failed its QEMU smoke test [SRC].
   - Add a flags field: bit 0 = draw checkpoints on the panel, bit 1 = kick the watchdog.
   - From checkpoint 2 on (after `early_ioremap_init`), draw the checkpoint number straight
     into LK's framebuffer: `0x7f2c0000` (from stock `atag,videolfb`), `a8r8g8b8`, stride 1920, 480x800, pre-rotated for
     `fbcon=rotate:3` [SRC: pinned DTS; [?] until seen on hardware]. A colour bar at checkpoint
     2 proves address + format.
   - Kick the MTK watchdog (`0x10007000`, reload register `+0x08`, key `0x1971`
     [SRC: `drivers/watchdog/mtk_wdt.c`]) at every checkpoint, so a slow boot is not
     mistaken for a hang.
2. **CI additions:** build `initcall-map.json` from `vmlinux` + `System.map`
   (`scripts/linux/lk-probes/initcall-map.py`), upload it with the kernel artifact.
3. **Local image generator** (`scripts/windows/mk-ckpt-image.ps1`):
   patch the `X04GCKPT` fields in `Image.gz`, append the DTB, write an Android boot v2 image
   from `configs/bootimg-x04g.env`. No Python/WSL needed. Header is parsed back and checked;
   ramdisk/DTB overlaps with firmware RAM are refused. Fallback if LK rejects it: build the
   images in CI with the existing bash script.
4. Push a `dev/...` branch (not `main`), run the workflow, download one kernel artifact.

Deliverable: one kernel artifact from which any checkpoint image can be generated locally.

## 3. Phase 1B - find the exact hanging initcall

**Primary test, one boot:** `T-trace` = normal kernel + our DTB, `reset_at=24`,
panel trace on, watchdog kick on. It behaves like this:

- hang before C24 -> the last number stays on screen (e.g. `L6 123`) and the watchdog
  resets ~62 s after that checkpoint;
- full boot -> it resets at C24, so the unattended batch can continue.

Then, in order:

1. If the screen shows a number: map it with `initcall-map.json` to the function name.
2. If the screen shows nothing: batch `C23` (level 6/7 boundary) and a coarse grid over
   level 6 (every 32nd initcall), then narrow the interval. This is the same
   `x04g-probe-batch.ps1` flow that already produced batch 1.
3. Confirm the culprit: image `N` must reset fast, image `N+1` must hit the watchdog.
4. Targeted variants from the same kernel (only cmdline/DTB changes):
   - `initcall_blacklist=<suspects>` (OPTEE, TEE, eFuse, HW RNG, thermal, DEVAPC, DRM);
   - unpatched 512 MiB DTS without our extra reserved-memory nodes (A/B for patch 0001);
   - `maxcpus=1`, `clk_ignore_unused`, `pd_ignore_unused` already in the cmdline.
5. Watchdog check: a trace boot that runs past 62 s without resetting proves the early kick
   works. If it still resets at ~62 s, the kick is wrong and the checkpoint result is
   "not reached" only, not "hung".

**Deliverable:** one named function (or a short list) in `STATUS.md`, with the evidence.

## 4. Phase 1C - minimal kernel to userspace (runs in parallel)

Independent of bisection and directly aimed at your first goal:

- `configs/x04g-bringup.config`: keep only core SoC infra (clocks, pinctrl, pwrap,
  MT6392 regulators, timer) + MUSB/TPHY + gadget configfs ACM/NCM. Everything not needed
  to reach init and USB becomes a module or is off. No DRM/DSI in this first build.
- Build in Actions, boot with the diagnostic initramfs.
- If userspace comes up: USB serial shell + NCM network are the first two milestones.
- Then `insmod` the suspects one at a time from the shell and watch for the hang. This can
  identify the driver without a full bisection.
- If the minimal kernel also hangs, its trace image points at a core driver, and we
  bisect that instead.

## 5. Phase 1D - compare with lscorcia's newest branch

- DTS `x04g-7.3` vs `x04g-7.4-rc6`: one hunk only (removal of the `rdma0_out`/`dsi_in`
  endpoint links) [SRC]. No boot-relevant difference seen.
- Kernel config: lscorcia's pmOS config is not in the kernel repo or its branches [SRC].
  If you have the gist (`58c575a5...`) or the pmaports MR, I will fetch and diff it.
  Otherwise I compare against the options documented in `docs/KERNEL_DEVELOPMENT.md` and
  note the ones we add (notably `CONFIG_OPTEE=y`, `CONFIG_TEE=y`).
- I do **not** bump the kernel to 7.4 yet: the hang should be found without changing two
  variables at once. A bump is recorded in `CHANGELOG.md` if it becomes necessary.

## 6. Phase 1E - optional ramoops persistent trace

Unproven, only after the screen/reset methods are in place:

- write a magic + last checkpoint into the stock persistent-RAM area `0x54400000` from
  `x04g_ckpt`;
- after reset, read it back with `mtkclient da peek 0x54400000 0x100` (VOL+ BootROM mode);
- if it survives, we get a trace even with a dead screen. If not, drop the idea.

## 7. Milestones after the hang is found

| # | Goal | Approach |
|---|---|---|
| 1 | Boot to userspace | fixed/minimal kernel + diagnostic initramfs [HW target] |
| 2 | SSH over USB | NCM link (`172.16.42.1`) + static dropbear in the initramfs/rootfs |
| 3 | Display | first simpledrm/fbcon on LK's framebuffer, then mtk-drm + DSI panel + backlight |
| 4 | Touch | `edt-ft5x06` module, evdev check |
| 5 | Wi-Fi | `linux-mt8167-consys` module + firmware from `lscorcia/firmware-xiaomi-x04g` |
| 6 | Fullscreen clock app | small fbdev/dumb-buffer app, autostart, software rendering |

Distribution stays postmarketOS/Alpine as decided in `docs/DISTRO_SELECTION.md`; the first
userspace is the busybox diagnostic initramfs, then a pmOS rootfs (built in CI or an Alpine
minirootfs bootstrap if pmbootstrap is impractical without WSL).

## 8. Safety rules (unchanged)

- No eMMC write until a full backup exists, verifies (`scripts/verify_backup.py` exit 0) and
  is copied to a second disk.
- Never write/erase preloader, boot0/boot1, LK/TEE or the GPT.
- Every write/erase command will be shown to you with its undo path, and I wait for your
  explicit "yes".
- Phase 1 uses `fastboot boot` only: the image lives in RAM; unplugging returns to stock.

## 9. What I need from you

1. Read this plan; say go / change something.
2. Approval to push a `dev/...` branch to `adamk324/X04G_LINUX` and run Actions (no device
   writes involved).
3. When hardware tests start: clock connected, ADB authorized (so the batch can switch to
   fastboot), and a phone ready to film the panel for `T-trace`.
4. Tell me if a stock `boot.img` backup is available for cross-checking the boot-image
   generator; if not, the first `fastboot boot` validates it.
5. Tell me if you have lscorcia's pmOS config gist or pmaports MR link.
