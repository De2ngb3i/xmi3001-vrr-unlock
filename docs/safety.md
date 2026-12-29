# Safety, risks and recovery

> **No warranty. No liability. You flash at your own risk.** See `LICENSE` — its additional
> firmware-modification disclaimer is part of the license.

## What can go wrong

- **Bricked monitor.** If the erase/program sequence is interrupted (power loss, cable pulled, PC
  sleep) or a wrong image is written, the monitor may not boot. Recovery without a working boot block
  requires opening the monitor and reading/writing the SPI flash with an external programmer
  (e.g. CH341A + SOIC-8 clip), which is not always possible or safe.
- **Voided warranty.** Any firmware modification can be detected and is outside the manufacturer's
  warranty terms.
- **Lost settings.** Calibration/settings stored in flash may be affected if the wrong data is written.
- **Unsupported firmware.** Flashing an image built for a different dump may render the monitor unusable.
- **Unexpected behaviour of the patched firmware.** The monitor now reports capabilities it did not
  report before; VRR with HDR/overdrive/adapters was not tested. Rollback restores stock.

## What the tools do to limit the risk

- `patch-flash.js` verifies the SHA-256 of the **entire 2 MiB input dump** against the single supported
  value and verifies the SHA-256 of the produced image; on any mismatch nothing is written.
- `write-flash.ps1` accepts only the T7 image or the original dump (both checked by SHA-256) and asks
  you to type `YES`.
- Only three 4 KiB sectors are erased/programmed: `0x32000`, `0x30000`, `0x10000`. The rest of the
  flash (boot loader, calibration, OSD strings, etc.) is not touched.
- Every sector is read back and compared with the intended image before moving on. If anything fails,
  the script stops and **keeps the ISP session open** (`0x24` is not sent) so the monitor does not
  exit ISP mode mid-operation; do not power off, fix the cause and retry.
- `read-flash.ps1` reads the flash twice and refuses to write a dump when the two passes differ.

## Pre-flight checklist

- [ ] I have read this file and `LICENSE`, and I accept the risk.
- [ ] I have a working full 2 MiB dump (`xmi3001-flash-dump1.bin`) and its SHA-256 is
      `01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7`.
- [ ] The monitor is connected to the NVIDIA GPU via **HDMI** (for the ISP/DDC channel) and via
      DisplayPort for normal use; no hub/adapter/dock in between.
- [ ] The PC will not sleep, and the monitor and PC will not lose power during the write.
- [ ] I saved the original dump somewhere outside this repository folder (it is gitignored).
- [ ] I understand that the patch is built and tested for **FW V0.0.7 / build 20250818_141226** only.

## If something fails

1. Do **not** power off the monitor.
2. Save the console output.
3. If the script says `ISP session kept open`, re-run `write-flash.ps1` (it re-enters ISP mode at
   attempt 0 normally).
4. If the monitor no longer shows a picture after a completed write, flash the original dump back
   with `tools\rollback.ps1` and retry; if that is impossible, the flash can be restored with an
   external SPI programmer using the full original dump.
5. If the monitor no longer responds on I2C `0x49` at all, an external SPI programmer is the only
   recovery path.

## What this repository does not contain

No vendor firmware image, no full dump, no patched driver and no NVIDIA binaries. You bring your own
dump; the patcher derives the image from it deterministically.
