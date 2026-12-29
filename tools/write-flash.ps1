# SPDX-License-Identifier: MIT
# No warranty. WRITES monitor firmware - use at your own risk. See LICENSE.
#
# write-flash.ps1 - writes the patched (or original) image to the Xiaomi A27Qi (2026) / XMI3001
# SPI flash through the MStar ISP gateway (I2C 0x49 over HDMI DDC) using NVAPI I2C.
#
# Only two images are accepted, checked by SHA-256:
#   7047ee764e092a6a1bafc6298e50d23e8ab0f4b98c9748c4ca15a4393389dcda  T7 VRR patch (built by patch-flash.js)
#   01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7  original dump (rollback)
#
# Erases + programs + verifies only the 3 sectors that T7 touches: 0x32000, 0x30000, 0x10000 (4 KiB each).
# On any failure the script stops and keeps the ISP session open (no 0x24), exactly like the verified run.
#
# usage:
#   powershell -ExecutionPolicy Bypass -File tools\write-flash.ps1 -Image .\flash-t7-patched.bin
#   powershell -ExecutionPolicy Bypass -File tools\write-flash.ps1 -Image .\flash-t7-patched.bin -Mask 0x100 -Yes
param(
    [Parameter(Mandatory = $true)][string]$Image,
    [string]$Mask = 'auto',
    [switch]$Yes
)
$ErrorActionPreference = 'Stop'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argList = @('-NoProfile','-ExecutionPolicy','Bypass','-File', ('"' + $PSCommandPath + '"'), '-Image', ('"' + (Resolve-Path $Image).Path + '"'), '-Mask', $Mask)
    if ($Yes) { $argList += '-Yes' }
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList | Out-Null
    exit 0
}

if (-not (Test-Path -LiteralPath $Image)) { Write-Host "ERROR: image not found: $Image"; exit 1 }
$imgPath = (Resolve-Path -LiteralPath $Image).Path
$imgHash = (Get-FileHash -LiteralPath $imgPath -Algorithm SHA256).Hash.ToLowerInvariant()
$T7_HASH   = '7047ee764e092a6a1bafc6298e50d23e8ab0f4b98c9748c4ca15a4393389dcda'
$ORIG_HASH = '01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7'
if ($imgHash -eq $T7_HASH) { $what = 'T7 VRR patch' }
elseif ($imgHash -eq $ORIG_HASH) { $what = 'ORIGINAL firmware (rollback)' }
else {
    Write-Host "ERROR: image sha256 is neither the T7 patch nor the original dump. Refusing to flash."
    Write-Host "  got      $imgHash"
    Write-Host "  expected $T7_HASH (T7) or $ORIG_HASH (original)"
    exit 1
}

Write-Host ""
Write-Host "==================== WARNING ===================="
Write-Host " This will ERASE and REPROGRAM 3 sectors of your monitor's SPI flash."
Write-Host " A failed flash can permanently brick the monitor and void its warranty."
Write-Host " Image : $imgPath"
Write-Host " SHA256: $imgHash"
Write-Host " Kind  : $what"
Write-Host " Mask  : $Mask"
Write-Host " You do this entirely at your own risk. No warranty, no liability (see LICENSE)."
Write-Host "================================================="
if (-not $Yes) {
    $answer = Read-Host "Type YES (uppercase) to continue"
    if ($answer -cne 'YES') { Write-Host "Aborted. Nothing was written."; exit 1 }
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Collections.Generic;
using System.Threading;

public static class MstarFlash
{
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate IntPtr QIDel(uint id);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryW(string p);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] static extern IntPtr GetProcAddress(IntPtr h, string n);
    [StructLayout(LayoutKind.Sequential)]
    struct Info { public uint version; public uint displayMask; public byte bIsDDCPort; public byte i2cDevAddress; public IntPtr reg; public uint regSize; public IntPtr data; public uint cbSize; public uint i2cSpeed; public uint i2cSpeedKhz; public byte portId; public uint bIsPortIdSet; }
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnInit();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnEnumGpus(IntPtr[] h, out uint n);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnI2C(IntPtr gpu, ref Info info);

    static IntPtr hGpu; static uint mask; static FnI2C fR, fW; static List<string> log;

    static int Raw(bool wr, byte addr8, byte[] reg, byte[] data)
    {
        var info = new Info();
        info.version = (uint)(Marshal.SizeOf(typeof(Info)) | (3 << 16));
        info.displayMask = mask; info.bIsDDCPort = 1; info.i2cDevAddress = addr8; info.i2cSpeed = 27;
        IntPtr rp = IntPtr.Zero, dp = IntPtr.Zero;
        if (reg != null && reg.Length > 0) { rp = Marshal.AllocHGlobal(reg.Length); Marshal.Copy(reg, 0, rp, reg.Length); }
        if (data != null && data.Length > 0) { dp = Marshal.AllocHGlobal(data.Length); Marshal.Copy(data, 0, dp, data.Length); }
        info.reg = rp; info.regSize = (uint)(reg != null ? reg.Length : 0);
        info.data = dp; info.cbSize = (uint)(data != null ? data.Length : 0);
        int st = wr ? fW(hGpu, ref info) : fR(hGpu, ref info);
        if (!wr && st == 0 && data != null && data.Length > 0) Marshal.Copy(dp, data, 0, data.Length);
        if (dp != IntPtr.Zero) Marshal.FreeHGlobal(dp);
        if (rp != IntPtr.Zero) Marshal.FreeHGlobal(rp);
        return st;
    }
    static int W(byte[] all)
    {
        int st = Raw(true, (byte)(0x49 << 1), null, all);
        if (st != 0 && all.Length > 1)
        {
            var rest = new byte[all.Length - 1]; Array.Copy(all, 1, rest, 0, rest.Length);
            st = Raw(true, (byte)(0x49 << 1), new byte[] { all[0] }, rest);
        }
        return st;
    }
    static bool Wok(byte[] all, string what)
    {
        int st = W(all);
        if (st != 0) log.Add(string.Format("  W {0} FAILED st={1}", what, st));
        return st == 0;
    }
    static byte[] R0(int n)
    {
        var d = new byte[n];
        int st = Raw(false, (byte)((0x49 << 1) | 1), null, d);
        if (st != 0) log.Add("  R0 FAILED st=" + st);
        return d;
    }
    static void EndCs() { W(new byte[] { 0x12 }); Thread.Sleep(15); }

    static byte ReadSr()
    {
        Wok(new byte[] { 0x10, 0x05 }, "RDSR cmd");
        Thread.Sleep(25);
        Wok(new byte[] { 0x11 }, "RDSR 11");
        Thread.Sleep(15);
        var d = R0(1);
        EndCs();
        return d[0];
    }
    static bool WaitBusy(int maxMs, string what)
    {
        var sw = System.Diagnostics.Stopwatch.StartNew();
        while (true)
        {
            byte sr = ReadSr();
            if ((sr & 0x01) == 0) return true;
            if (sw.ElapsedMilliseconds > maxMs) { log.Add(string.Format("  TIMEOUT waiting WIP=0 ({0}), sr=0x{1:X2}", what, sr)); return false; }
            Thread.Sleep(10);
        }
    }
    static bool WriteEnable()
    {
        Wok(new byte[] { 0x10, 0x06 }, "WREN");
        Thread.Sleep(10);
        EndCs();
        Thread.Sleep(10);
        return true;
    }
    static bool EraseSector(int addr)
    {
        log.Add(string.Format("erase sector 0x{0:x}", addr));
        WriteEnable();
        Wok(new byte[] { 0x10, 0x20, (byte)((addr >> 16) & 0xFF), (byte)((addr >> 8) & 0xFF), (byte)(addr & 0xFF) }, "ERASE");
        Thread.Sleep(20);
        EndCs();
        bool ok = WaitBusy(5000, "erase");
        log.Add(string.Format("  erase done ok={0}", ok));
        return ok;
    }
    static bool ProgramPage(int addr, byte[] data, int off, int len)
    {
        WriteEnable();
        var buf = new byte[5 + len];
        buf[0] = 0x10; buf[1] = 0x02;
        int a = addr + off;
        buf[2] = (byte)((a >> 16) & 0xFF); buf[3] = (byte)((a >> 8) & 0xFF); buf[4] = (byte)(a & 0xFF);
        Array.Copy(data, addr + off, buf, 5, len);
        int st = W(buf);
        Thread.Sleep(15);
        EndCs();
        if (st != 0) { log.Add(string.Format("  PP 0x{0:x} len {1} FAILED st={2}", a, len, st)); return false; }
        return WaitBusy(1000, "pp");
    }
    static byte[] ReadFlash(int addr, int len)
    {
        Wok(new byte[] { 0x10, 0x03, (byte)((addr >> 16) & 0xFF), (byte)((addr >> 8) & 0xFF), (byte)(addr & 0xFF) }, "READ cmd");
        Thread.Sleep(20);
        Wok(new byte[] { 0x11 }, "READ 11");
        Thread.Sleep(15);
        var d = R0(len);
        EndCs();
        return d;
    }

    static bool IsXmiEdid(byte[] d)
    {
        if (d.Length < 16) return false;
        for (int i = 0; i + 4 <= d.Length; i++)
            if (d[i] == 0x61 && d[i+1] == 0xA9 && d[i+2] == 0x01 && d[i+3] == 0x30) return true;
        string t = System.Text.Encoding.ASCII.GetString(d);
        if (t.Contains("Mi Monitor")) return true;
        return false;
    }
    static uint DetectMask()
    {
        for (int b = 0; b < 24; b++)
        {
            uint m = 1u << b; mask = m;
            var d = new byte[128];
            int st = Raw(false, (byte)((0x50 << 1) | 1), new byte[] { 0x00 }, d);
            if (st == 0 && IsXmiEdid(d))
            {
                log.Add(string.Format("XMI EDID found on displayMask 0x{0:x}", m));
                return m;
            }
        }
        mask = 0; return 0;
    }

    public static List<string> Run(string imagePath, string maskHex)
    {
        log = new List<string>();
        try
        {
            IntPtr mod = LoadLibraryW(System.IO.Path.Combine(Environment.SystemDirectory, "nvapi64.dll"));
            if (mod == IntPtr.Zero) { log.Add("ERROR: nvapi64.dll not found (NVIDIA driver required)"); return log; }
            var qi = (QIDel)Marshal.GetDelegateForFunctionPointer(GetProcAddress(mod, "nvapi_QueryInterface"), typeof(QIDel));
            Func<uint, IntPtr> res = id => { IntPtr p = qi(id); if (p == IntPtr.Zero) throw new Exception("QI fail"); return p; };
            if (((FnInit)Marshal.GetDelegateForFunctionPointer(res(0x0150e828), typeof(FnInit)))() != 0) { log.Add("ERROR: NvAPI_Initialize failed"); return log; }
            var eG = (FnEnumGpus)Marshal.GetDelegateForFunctionPointer(res(0xe5ac921f), typeof(FnEnumGpus));
            var g = new IntPtr[64]; uint gc; eG(g, out gc); hGpu = g[0];
            fR = (FnI2C)Marshal.GetDelegateForFunctionPointer(res(0x2fde12c5), typeof(FnI2C));
            fW = (FnI2C)Marshal.GetDelegateForFunctionPointer(res(0xe812eb07), typeof(FnI2C));

            string mh = maskHex.Trim().ToLower();
            if (mh == "auto" || mh == "detect")
            {
                uint dm = DetectMask();
                if (dm == 0) { log.Add("ERROR: XMI3001 EDID not found on any displayMask 0..23. Connect the monitor (HDMI or DP) and retry, or pass -Mask explicitly."); return log; }
            }
            else { mask = Convert.ToUInt32(maskHex, 16); }
            log.Add(string.Format("mask=0x{0:x}", mask));

            var image = System.IO.File.ReadAllBytes(imagePath);
            if (image.Length != 0x200000) { log.Add("ERROR: image must be 2097152 bytes"); return log; }

            bool entered = false;
            for (int t = 0; t < 80 && !entered; t++)
            {
                int st = W(new byte[] { 0x4D, 0x53, 0x54, 0x41, 0x52 });
                Thread.Sleep(150);
                if (st == 0) { entered = true; log.Add("MSTAR entered at attempt " + t); }
                else { Thread.Sleep(400); }
            }
            if (!entered) { log.Add("could not enter ISP (no ACK)"); return log; }
            Thread.Sleep(200);

            byte sr = ReadSr();
            log.Add(string.Format("SR before = 0x{0:X2}", sr));
            if ((sr & 0x3C) != 0)
            {
                log.Add("clearing block-protect bits");
                WriteEnable();
                Wok(new byte[] { 0x10, 0x01, 0x00 }, "WRSR");
                Thread.Sleep(15); EndCs(); Thread.Sleep(20);
                sr = ReadSr();
                log.Add(string.Format("SR after clear = 0x{0:X2}", sr));
            }

            // same order as the verified T7 flash: 0x32000, 0x30000, 0x10000
            int[] sectors = new int[] { 0x32000, 0x30000, 0x10000 };
            bool allOk = true;
            foreach (int sec in sectors)
            {
                if (!EraseSector(sec)) { allOk = false; break; }
                bool progOk = true;
                const int chunk = 16;
                for (int off = 0; off < 4096 && progOk; off += chunk)
                {
                    int pageOff = (sec + off) & 0xFF;
                    if (pageOff + chunk > 256) { log.Add("chunk would cross page boundary"); progOk = false; break; }
                    progOk = ProgramPage(sec, image, off, chunk);
                }
                if (!progOk) { allOk = false; log.Add("program failed; stop"); break; }
                Thread.Sleep(50);
                var back = ReadFlash(sec, 4096);
                int bad = 0;
                for (int i = 0; i < 4096; i++) if (back[i] != image[sec + i]) bad++;
                log.Add(string.Format("sector 0x{0:x} verify: mismatches={1} -> {2}", sec, bad, bad == 0 ? "OK" : "FAIL"));
                if (bad != 0) { allOk = false; break; }
            }
            if (allOk) { W(new byte[] { 0x12 }); Thread.Sleep(20); W(new byte[] { 0x24 }); log.Add("ALL SECTORS OK, exited ISP (0x24)"); }
            else { log.Add("STOPPED ON FAILURE: 0x24 NOT sent, ISP session kept open"); }
        }
        catch (Exception e) { log.Add("EXCEPTION: " + e.Message + " ; 0x24 NOT sent"); }
        return log;
    }
}
'@
[MstarFlash]::Run($imgPath, $Mask) | ForEach-Object { $_ }
