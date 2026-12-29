# How it works

## The problem: NVIDIA gates VRR on two DPCD bits

On DisplayPort, VESA Adaptive-Sync requires the sink (monitor) to declare in its DPCD that it can ignore
the MSA timing parameters:

| DPCD address | bit | Meaning |
|---|---|---|
| `0x00007` | 6 | `MSA_TIMING_PAR_IGNORED` |
| `0x02214` | 0 | `ADAPTIVE_SYNC_SDP_SUPPORTED` |

The Xiaomi A27Qi (2026) (EDID `XMI3001`, MStar MST9U scaler) does not set the first bit, so the NVIDIA
driver never marks it as VRR capable. This was verified against the open kernel modules and the
`nvlddmkm.sys` binary (driver 32.0.16.2147 / 621.47):

- `DeviceImpl::getIgnoreMSACap()` reads DPCD `0x00007` bit 6;
- `DeviceImpl::getAsyncSDPSupported()` reads `0x00007` bit 6 and `0x02214` bit 0;
- the Windows KMD exposes the result as `IsVRRCapable` through `NvAPI_DISP_GetMonitorCapabilities`,
  which is what the "G-SYNC Compatible" toggle in NVIDIA App / NVCP depends on.

Things that do **not** help, because the gate is read directly from DPCD over AUX and not from EDID or
registry tunables (all tried on this monitor):

- EDID overrides (CRU-style AMD FreeSync VSDB / HDMI Forum VRR blocks);
- the NVIDIA display tunables (`enableVrrDisplayValidation`, `VRRAlwaysOn`, `enableAdaptiveSync`, ...);
- patching `getIgnoreMSACap` alone in the driver.

Patching the driver itself works (and was used during research), but requires test signing and
Secure Boot off. That is not acceptable as a permanent solution.

## The fix: make the monitor tell the truth about its own hardware

The scaler can do adaptive sync — with the driver forced to treat it as VRR capable, G-SYNC Compatible
engages and the panel tracks variable frame pacing without artifacts. The patch makes the monitor's
firmware set the DPCD bit itself, so the **stock signed NVIDIA driver** sees a normal Adaptive-Sync
sink. Nothing on the Windows side is modified: Secure Boot stays on, no test certificate, no patched
kernel driver.

## Firmware layout (MStar MST9U / AEON R2 core)

- SPI flash: 2 MiB (absent from this repository, you dump your own).
- `0x30080` — container / crt0 block, loaded uncompressed at RAM `0x200000`.
- `0x33880` — main firmware, decompressed by stage 2 and loaded at RAM `0x203800`.
- `0x10014` — container CRC-32 (poly `0x04C11DB7`, MSB-first, init 0, no xorout, LE) over
  `[0x30080, 0xD40BC)`.

All code addresses below are runtime (RAM) addresses; the patch writes them at the corresponding flash
offsets.

## The T7 patch

T7 changes **109 bytes in three ranges**: `0x10014..0x10017`, `0x30244..0x30247`, `0x32280..0x322FA`
(see `evidence/t7-diff-vs-original.txt`).

1. **crt0 redirect** — flash `0x30244` (runtime `0x2001C4`): `bg.j 0x276CAF` → `bg.j 0x202200`.
   Instead of entering main directly, crt0 runs a small installer placed in the unused space after
   the crt0 block.

2. **Installer** — flash `0x32280` (runtime `0x202200`, 92 bytes):
   writes three patches into the RAM copy of the decompressed main firmware, issues
   `op3d 0x14000005` (cache sync), then jumps to the original main entry `0x276CAF`:

   | runtime (file in decompressed main) | original | patched | effect |
   |---|---|---|---|
   | `0x21F27F` (`0x1BA7F`) | `bg.jal 0x124C7` | `bg.jal 0x202260` | hook inside the per-port init loop of handler `0x1B9E6` (called with `r11 = port, r3 = port, r4 = 1`) |
   | `0x214A2F` (`0x1122F`) | `bn.beqi r4,1,0x11261` | `bn.j 0x11261` | in `0x1120B(port, flag)` force the "SET" branch for port 0 |
   | `0x214A5E` (`0x1125E`) | `bn.bnei r4,1,0x11232` | `bn.j 0x11261` | same for ports 1/2 |

   `0x1120B(port, flag)` sets/clears bit 6 of the per-port registers `base+0x1103` and `base+0x12E8`
   (port bases `0`, `0x300`, `0xE00`). After the patch both branches always go to "SET".

3. **Stub** — flash `0x322E0` (runtime `0x202260`, 27 bytes), runs on every hook hit:
   - `bg.jal 0x215CC7` — original `0x124C7(port, 1)`;
   - `0x1120B(port, 1)` — sets bit 6 of the per-port registers;
   - `0x12842(port, 7, 0xC0)` — the DPCD write dispatcher. Address `7` is special-cased there
     (bit 7 → bit 0 of `base+0x1104`, bit 6 → bit 6 of `base+0x1103`, bits 3:0 → `base+0x11EF`),
     so DPCD `0x00007` reads back as `0xC0`;
   - `bg.j 0x21F283` — returns to the port-init loop right after the original call site.

4. **Container CRC** — flash `0x10014`: `0x82999C55` → `0x0271C53B` (LE bytes `3b c5 71 02`), so the
   firmware integrity check accepts the modified container.

The patched image is rebuilt deterministically by `tools/patch-flash.js` from the original 2 MiB dump
(verified SHA-256 in → verified SHA-256 out).

## Flashing

- `tools/read-flash.ps1` talks to the monitor's MStar ISP gateway (I2C `0x49` on the HDMI DDC bus, via
  NVAPI I2C) without opening the monitor. A 2 MiB dump is read twice and compared.
- `tools/write-flash.ps1` erases, programs and verifies only the three 4 KiB sectors that T7 touches:
  `0x32000` (installer + stub), `0x30000` (crt0 jump) and `0x10000` (container CRC). The rest of the
  flash is untouched.
- `tools/rollback.ps1` writes the original dump back the same way.

The flash console output of the verified run is in `evidence/t7-flash-console-output.txt`.

## Verification

After flashing, on the stock signed driver and Secure Boot ON, the NVIDIA driver reports
`IsVRRCapable = 1`, the G-SYNC Compatible toggle appears, and the monitor follows variable frame pacing:
a VBlank probe recorded refresh rates moving between ~47 Hz and ~120 Hz while a fullscreen frame pacer
stepped through target frame rates (see the project issue/README for the test tools).

## Why not the alternatives

- **EDID override** — the gate does not read EDID.
- **Driver patch** — works, but requires test signing and Secure Boot off (and the driver is NVIDIA's
  copyrighted binary, so it cannot be redistributed).
- **DPCD emulator hardware** — does not exist as an off-the-shelf product for this signal path.
- **Monitor firmware patch (this project)** — the only approach that leaves the Windows side stock and
  signed.
