<p align="center"><b>English</b> · <a href="README.ru.md">Русский</a></p>

# XMI3001 VRR Unlock — Xiaomi 2K Monitor A27Qi (2026)

> ## ⚠️ READ THIS FIRST — DISCLAIMER
>
> - **Unofficial hobby project.** Not affiliated with, endorsed by, or supported by Xiaomi, NVIDIA or MediaTek/MStar.
> - **It modifies your monitor's firmware.** A failed or wrong flash can **permanently brick the monitor** and **void its warranty**; recovery may require opening it and using an SPI programmer.
> - **Supported firmware: one version only** — FW V0.0.7, build `20250818_141226`, original dump SHA-256 `01727fa3…0463f7`. Flashing anything else is not supported; the patcher refuses unknown dumps.
> - **Back up your flash first** (read it twice, compare hashes) and keep the dump. If you do not understand the risk, **do not flash**.
> - **Provided "as is", without warranty of any kind. The author accepts no responsibility or liability** for any damage, bricked hardware, lost data, voided warranty or any other consequences. **You use it entirely at your own risk.**
> - No vendor firmware or driver binaries are included in this repository.
> - Xiaomi, NVIDIA, G-SYNC, FreeSync and all other product names are trademarks or registered trademarks of their respective owners. They are used here only to describe compatibility.

## What this is

The **Xiaomi 2K Monitor A27Qi (2026)** (also sold as P27QDA-RAGL; EDID `XMI3001` / "Mi Monitor";
27″ 2560×1440 @ 120 Hz, MStar MST9U scaler) has hardware that can do variable refresh, but its
firmware never declares Adaptive-Sync in DPCD (`0x00007` bit 6 is 0). The NVIDIA driver gates
G-SYNC Compatible / VRR on exactly that bit, so the option never appears — no matter what EDID
override or registry tunable you try.

This project patches **the monitor's own firmware** so that it reports the missing bit. Result:

- **VRR / G-SYNC Compatible works on the stock, signed NVIDIA driver.**
- **Secure Boot stays ON**, no test signing, no unsigned kernel driver, nothing to trip anti-cheats.
- Only the monitor flash changes; Windows, the GPU driver and the rest of the system stay stock.

Tested on **one unit**, firmware **V0.0.7** (build `20250818_141226`), with driver 32.0.16.2147 (621.47),
Secure Boot ON, across reboots. **Other firmware versions are not supported** — the patcher refuses any
dump whose SHA-256 differs.

## Supported firmware

| Monitor | EDID | FW | Build | Original dump SHA-256 | Status |
|---|---|---|---|---|---|
| Xiaomi 2K Monitor A27Qi (2026) | `XMI3001` "Mi Monitor", 27″ 2560×1440@120Hz | V0.0.7 | 2025-08-18 `20250818_141226` | `01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7` | Tested on 1 unit |

Notes:
- This is **not** the 2025 A27Qi (100 Hz, different firmware) and not the G27Qi gaming line.
- Internal firmware strings: `MODEL: C-SG2701G03-2`; scaler family **MStar MST9U**.
- The PANEL string is deliberately not listed — it was not verified.
- See [docs/supported-firmware.md](docs/supported-firmware.md) for how to identify your firmware.

## Requirements

- Windows 10/11 (x64), an NVIDIA GPU with the stock NVIDIA driver installed, PowerShell **as Administrator**.
- [Node.js](https://nodejs.org/) (to run `patch-flash.js`).
- Monitor connected over **HDMI** as well as DisplayPort for the flashing step: the MStar ISP gateway
  (I2C `0x49`) lives on the HDMI DDC bus. VRR itself works over DisplayPort.
- Do not disconnect power or unplug the cables while flashing.

## Quick start

Run everything from the repository root, in an elevated PowerShell.

### 1. Back up your flash (mandatory)

```powershell
powershell -ExecutionPolicy Bypass -File tools\read-flash.ps1
```

Reads the 2 MiB SPI flash twice, compares both passes and writes `.\xmi3001-flash-dump1.bin`.
It prints `sha256 = …`. It **must** be

```
01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7
```

If it is not, stop: your firmware version is not supported (keep the dump as a backup, but do not
flash anything). If you want the backup under another name, use `-Out .\my-backup.bin`.

### 2. Build the patched image

```powershell
node tools\patch-flash.js .\xmi3001-flash-dump1.bin .\flash-t7-patched.bin
```

The script verifies the input dump hash and the output hash and refuses to produce anything for a
different dump. Expected output ends with:

```
output sha256 7047ee764e092a6a1bafc6298e50d23e8ab0f4b98c9748c4ca15a4393389dcda OK
```

### 3. Flash it

```powershell
powershell -ExecutionPolicy Bypass -File tools\write-flash.ps1 -Image .\flash-t7-patched.bin
```

The script accepts only the T7 image or the original dump (both checked by SHA-256), asks you to type
`YES`, then erases, programs and verifies the three 4 KiB sectors that the patch touches. Expected output:

```
XMI EDID found on displayMask 0x100
mask=0x100
MSTAR entered at attempt 0
SR before = 0x00
erase sector 0x32000
  erase done ok=True
sector 0x32000 verify: mismatches=0 -> OK
erase sector 0x30000
  erase done ok=True
sector 0x30000 verify: mismatches=0 -> OK
erase sector 0x10000
  erase done ok=True
sector 0x10000 verify: mismatches=0 -> OK
ALL SECTORS OK, exited ISP (0x24)
```

If it stops on failure (`0x24 NOT sent`), do not power off the monitor and retry; see
[docs/safety.md](docs/safety.md).

### 4. Enable VRR and check

- NVIDIA Control Panel → *Set up G-SYNC* → *Enable G-SYNC, G-SYNC Compatible* → select the monitor →
  Apply. (NVIDIA App → System → Display shows the same toggle.) A replug / reboot may be needed.
- Optional check: build and run `verify/VBlankProbe.cs` / `verify/VrrTest.cs` (see
  [verify/README.md](verify/README.md)); the refresh rate should follow the frame rate instead of
  staying fixed at 120 Hz.

### Rollback

```powershell
powershell -ExecutionPolicy Bypass -File tools\rollback.ps1 -Dump .\xmi3001-flash-dump1.bin
```

Writes your original dump back to the same three sectors (same verification). Or simply re-run
`tools\write-flash.ps1 -Image .\xmi3001-flash-dump1.bin`.

## Repository layout

```
tools/read-flash.ps1     dump the SPI flash via MStar ISP (I2C 0x49 over HDMI DDC / NVAPI), 2 passes compared
tools/patch-flash.js     verify dump hash -> build T7 image (109 changed bytes) -> verify output hash
tools/write-flash.ps1    erase / program / verify the 3 sectors (0x10000, 0x30000, 0x32000)
tools/rollback.ps1       restore the original dump
firmware/versions.json   machine-readable identification of the supported firmware
docs/how-it-works.md     the NVIDIA DPCD gate and the exact T7 firmware patch (addresses, offsets, CRC)
docs/supported-firmware.md  how to identify your monitor/firmware and what is not supported
docs/safety.md           risks, recovery notes, pre-flight checklist
docs/evidence/           flash console output, full T7 diff vs original, firmware identification
verify/                  small Windows test tools (VBlank probe, OpenGL frame pacer)
```

## How it works (short version)

NVIDIA's `DeviceImpl::getIgnoreMSACap()` / `getAsyncSDPSupported()` read DPCD `0x00007` bit 6
(`MSA_TIMING_PAR_IGNORED`) and `0x02214` bit 0. This monitor leaves them at 0. The T7 patch installs a
small hook in the monitor's AEON R2 firmware so every port's init path forces the bit and answers DPCD
`0x00007` as `0xC0`; the container CRC is refreshed. Nothing on the PC side is modified. Full technical
description: [docs/how-it-works.md](docs/how-it-works.md).

## Evidence

- `docs/evidence/t7-flash-console-output.txt` — console output of the verified T7 flash (captured from the session transcript).
- `docs/evidence/t7-diff-vs-original.txt` — all 109 differing bytes between the original dump and T7.
- `docs/evidence/firmware-service-info.txt` — firmware/build strings extracted from the dump.
- `firmware/versions.json` — hashes and identification in machine-readable form.

No vendor firmware, firmware image or driver binary is included.

## Limitations

- Tested on **one** monitor and **one** firmware version. Treat it as a single-unit proof of concept.
- If your A27Qi (2026) has a different firmware dump (different SHA-256), it is **not supported**. You
  can open an issue with your firmware version, build string and dump hash to help extend the list —
  do not attach the full dump unless you are comfortable sharing it.
- VRR behaviour with HDR, overdrive, different cables or through adapters/hubs was not tested.
- The monitor may report slightly different capabilities than stock while the patch is active
  (it now claims MSA timing can be ignored, which is what makes VRR work). Rollback restores stock.

## Related work and credits

- **magliocchetti/vrrforge** — Windows diagnostics for VRR on DP/HDMI chains, reads DPCD `0x0007` bit 6 and explains the verdict.
- **JonathanNakandala/mstar-monitor-firmware** — MStar MST9U/AEON R2 firmware tools, emulator, `aeon-cc` compiler and patching kit for other monitors.
- **shinyquagsire23/mstar_extract_decompress** and **ghidra-aeon** — MStar firmware decompression and Ghidra AEON processor support.
- **memues/mstar-monitor-firmware-dumper** — Linux read-only MStar ISP dumper.
- **timothe/samsung-scaler-mods**, **franc1sc0sv/monitor-firmware**, **Clemens2002/samsung-c34j791-firmware-mod** — examples of custom MStar firmware patches for other monitors (DDC/CI, FreeSync flicker).
- flashrom `mstarddc_spi` — reference for the MStar ISP protocol.

## License

[MIT](LICENSE) for the code and documentation, **plus an additional firmware-modification disclaimer**
that is part of the license: no warranty, no liability, you flash at your own risk. The license does not
cover any third-party firmware, drivers or trademarks, none of which are distributed here.
