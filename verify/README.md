# Verify VRR

Two small Windows test programs used to confirm that the display actually follows variable frame pacing.
They are optional — the simplest check is the *G-SYNC Compatible* toggle in NVIDIA Control Panel / NVIDIA App.

No prebuilt binaries are included; build them with the C# compiler that ships with .NET Framework
(`csc.exe`, usually at `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`).

## VBlankProbe

Measures the interval between vertical blanks of the primary display (D3DKMT vertical blank events).
With VRR active and a game/frame pacer presenting at a lower frame rate, the blank interval grows
accordingly (refresh rate drops from 120 Hz toward the presented frame rate); with a fixed-refresh
display it stays at ~8.3 ms.

```
csc /out:VBlankProbe.exe VBlankProbe.cs
VBlankProbe.exe 30 vblank.csv
```

Arguments: `<seconds> [outputCsv]`. Prints `events=<n>`; the CSV has `t_ms,interval_ms`.

## VrrTest

Fullscreen black OpenGL window that presents frames at a schedule of target frame rates
(120 fps for 3 s, 73.5 for 5 s, 60, 50, 48, 47, 44, 41, 38, 30, 24, 15 fps — about 57 s total at
time scale 1.0), logging the requested pace and swap timing to a CSV. Run `VBlankProbe` at the same
time to see the display refresh rate follow the schedule.

```
csc /target:winexe /out:VrrTest.exe VrrTest.cs /r:System.Windows.Forms.dll /r:System.Drawing.dll
VrrTest.exe result.csv 1.0
```

Arguments: `[outputCsv] [timeScale] [schedule]`, where `schedule` is an optional comma-separated list
like `120:3,60:5,30:5` (fps:seconds).

## Expected result on a patched Xiaomi A27Qi (2026)

With the stock signed NVIDIA driver, Secure Boot ON and G-SYNC Compatible enabled, the measured VBlank
rate moves with the schedule: roughly 120 Hz at 120 fps, around 60–75 Hz in the mid range and down to
~47 Hz at lower frame rates, then back to ~119 Hz — instead of staying fixed at 120 Hz. Recorded sample
from the verified unit: refresh moved between ~47 Hz and ~120 Hz over a 60 s run.
