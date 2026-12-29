# Supported firmware

| Monitor | EDID | FW | Build | Original dump SHA-256 | Patched (T7) SHA-256 | Status |
|---|---|---|---|---|---|---|
| Xiaomi 2K Monitor A27Qi (2026) / P27QDA-RAGL | `XMI3001` "Mi Monitor", 27″ 2560×1440@120Hz | V0.0.7 | 2025-08-18 `20250818_141226` | `01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7` | `7047ee764e092a6a1bafc6298e50d23e8ab0f4b98c9748c4ca15a4393389dcda` | Tested on 1 unit, Secure Boot ON, stock driver |

## What is NOT supported

- The **2025** Xiaomi A27Qi (100 Hz, different firmware) — do not flash.
- G27Qi / G27Qi 2026 and other Xiaomi gaming monitors — different hardware/firmware.
- Any A27Qi (2026) whose flash dump SHA-256 differs from the one above. The patch is
  firmware-version specific (hardcoded addresses, hook site, container CRC). The patcher checks the
  whole 2 MiB dump hash and refuses anything else, so an accidental flash of an unsupported version
  cannot happen through these tools.

## How to identify your firmware

1. Dump your flash with `tools/read-flash.ps1` (read-only). It prints the SHA-256 of the dump and tells
   you whether it matches the supported one.
2. Human-readable labels from the supported dump (for reference):
   - FW version: **V0.0.7** (`FW.Ver:` string in the OSD/service info)
   - Build stamp: **`20250818_141226`** = 2025-08-18 14:12:26 (flash record at `0x31280`: "Aug 18 2025" / 14:13:26)
   - Firmware model string: `C-SG2701G03-2`
   - Scaler family: MStar MST9U (firmware code strings `MST9U5`, `MST9U: %s @%s(%s)`)
   - EDID: `XMI3001`, name "Mi Monitor", 27″ 2560×1440@120Hz
   - The PANEL string is deliberately not listed — it was extracted from a config record but never
     verified, so it is not used as an identifier.
3. The dump hash is the authoritative identifier. FW version/build strings are informational.

See `evidence/firmware-service-info.txt` for the raw strings and hex.

## Help extend the list

If you have an A27Qi (2026) with a different firmware version and want to help: open an issue with
the dump SHA-256, the `FW.Ver` / build string if visible, and where/when the monitor was bought. Do
not attach the full dump unless you are comfortable sharing it (it is vendor firmware).
