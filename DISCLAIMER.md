# Disclaimer

This is an unofficial, personal hobby project. It is not affiliated with, endorsed by, or supported
by Xiaomi, NVIDIA, or MediaTek/MStar. Xiaomi, NVIDIA, G-SYNC, FreeSync and all other product names
are trademarks or registered trademarks of their respective owners; they are used here only to
describe compatibility.

The tools in this repository modify the firmware of a third-party monitor over the DDC / MStar ISP
interface. **Flashing modified firmware is inherently risky**: a failed or wrong flash can
permanently damage ("brick") the monitor and void its warranty. Recovery may require opening the
monitor and using an external SPI programmer.

Everything is provided **"as is", without warranty of any kind**. The author(s) accept **no
responsibility or liability** for any damage, bricked hardware, lost data, voided warranty or any
other consequences. **You use it entirely at your own risk.**

See `LICENSE` — the additional firmware-modification disclaimer there is part of the license.

Only one firmware version is supported (FW V0.0.7, build `20250818_141226`, original dump SHA-256
`01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7`); the patcher refuses any other
dump. No vendor firmware, firmware image or driver binary is distributed in this repository.
