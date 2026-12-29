# SPDX-License-Identifier: MIT
# No warranty. Modifies nothing (read-only), but talks to monitor DDC/ISP - use at your own risk. See LICENSE.
#
# read-flash.ps1 - dumps the SPI flash of the Xiaomi A27Qi (2026) / XMI3001 over the
# MStar ISP gateway (I2C address 0x49 on the HDMI DDC bus) using NVAPI I2C.
#
# The dump is read twice and the two passes are compared before anything is written.
# Result: a 2 MiB file (default .\xmi3001-flash-dump1.bin) + its SHA-256.
#
# Requirements:
#   - Windows 10/11, NVIDIA GPU + driver (nvapi64.dll), PowerShell as Administrator
#   - monitor reachable on the DDC bus (HDMI cable to the GPU; the monitor may be showing DP at the same time)
#
# usage:
#   powershell -ExecutionPolicy Bypass -File tools\read-flash.ps1
#   powershell -ExecutionPolicy Bypass -File tools\read-flash.ps1 -Out .\my-dump.bin -Mask 0x100
#
#   -Mask auto        scan display masks 0x1..0x800000 for the XMI3001 EDID (default)
#   -Mask 0x100       force a specific NVAPI display mask
#   -SinglePass       read once (faster, no verification - not recommended)
param(
    [string]$Out = (Join-Path (Get-Location) 'xmi3001-flash-dump1.bin'),
    [string]$Mask = 'auto',
    [switch]$SinglePass
)
$ErrorActionPreference = 'Stop'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argList = @('-NoProfile','-ExecutionPolicy','Bypass','-File', ('"' + $PSCommandPath + '"'), '-Out', ('"' + $Out + '"'), '-Mask', $Mask)
    if ($SinglePass) { $argList += '-SinglePass' }
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList | Out-Null
    exit 0
}

Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Threading;

public static class MstarDump
{
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate IntPtr QIDel(uint id);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryW(string p);
    [DllImport("kernel32.dll", CharSet = CharSet.Ansi)] static extern IntPtr GetProcAddress(IntPtr h, string n);
    [StructLayout(LayoutKind.Sequential)]
    struct Info { public uint version; public uint displayMask; public byte bIsDDCPort; public byte i2cDevAddress; public IntPtr reg; public uint regSize; public IntPtr data; public uint cbSize; public uint i2cSpeed; public uint i2cSpeedKhz; public byte portId; public uint bIsPortIdSet; }
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnInit();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnEnumGpus(IntPtr[] h, out uint n);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] delegate int FnI2C(IntPtr gpu, ref Info info);

    const int IMG_SIZE = 0x200000;
    const int BLOCK = 256;
    const string EXPECTED_SHA = "01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7";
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
    static byte[] R0(int n)
    {
        var d = new byte[n];
        int st = Raw(false, (byte)((0x49 << 1) | 1), null, d);
        if (st != 0) log.Add("  R0 FAILED st=" + st);
        return d;
    }
    static void EndCs() { W(new byte[] { 0x12 }); Thread.Sleep(15); }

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

    static bool ReadFlashBlock(int addr, int len, out byte[] data)
    {
        data = null;
        for (int attempt = 0; attempt < 3; attempt++)
        {
            if (W(new byte[] { 0x10, 0x03, (byte)((addr >> 16) & 0xFF), (byte)((addr >> 8) & 0xFF), (byte)(addr & 0xFF) }) != 0) continue;
            Thread.Sleep(20);
            if (W(new byte[] { 0x11 }) != 0) { EndCs(); continue; }
            Thread.Sleep(15);
            data = R0(len);
            EndCs();
            return true;
        }
        return false;
    }

    static byte[] ReadAll()
    {
        var buf = new byte[IMG_SIZE];
        for (int addr = 0; addr < IMG_SIZE; addr += BLOCK)
        {
            byte[] d;
            if (!ReadFlashBlock(addr, BLOCK, out d)) { log.Add(string.Format("ERROR: read failed at 0x{0:x}", addr)); return null; }
            Array.Copy(d, 0, buf, addr, BLOCK);
        }
        return buf;
    }

    static string Sha256Hex(byte[] data)
    {
        using (var sha = SHA256.Create())
        {
            var h = sha.ComputeHash(data);
            var sb = new System.Text.StringBuilder();
            foreach (var b in h) sb.Append(b.ToString("x2"));
            return sb.ToString();
        }
    }

    public static List<string> Run(string outPath, string maskHex, bool singlePass)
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

            bool entered = false;
            for (int t = 0; t < 80 && !entered; t++)
            {
                int st = W(new byte[] { 0x4D, 0x53, 0x54, 0x41, 0x52 }); // "MSTAR"
                Thread.Sleep(150);
                if (st == 0) { entered = true; log.Add("MSTAR entered at attempt " + t); }
                else Thread.Sleep(400);
            }
            if (!entered) { log.Add("ERROR: could not enter ISP (no ACK on 0x49). Check that the monitor is on an HDMI-connected DDC bus."); return log; }
            Thread.Sleep(200);

            var sw = System.Diagnostics.Stopwatch.StartNew();
            log.Add("reading flash (pass 1)...");
            byte[] first = ReadAll();
            if (first == null) { log.Add("ERROR: pass 1 failed; nothing written"); return log; }
            if (!singlePass)
            {
                log.Add(string.Format("reading flash (pass 2, verify)... ({0:F0}s)", sw.Elapsed.TotalSeconds));
                byte[] second = ReadAll();
                if (second == null) { log.Add("ERROR: pass 2 failed; nothing written"); return log; }
                int diff = 0;
                for (int i = 0; i < IMG_SIZE; i++) if (first[i] != second[i]) diff++;
                if (diff != 0) { log.Add(string.Format("ERROR: the two reads differ in {0} bytes - dump NOT written. Check cable/power and retry.", diff)); return log; }
                log.Add("two reads match");
            }
            File.WriteAllBytes(outPath, first);
            string sha = Sha256Hex(first);
            log.Add(string.Format("dump written: {0} ({1} bytes, {2:F0}s)", outPath, IMG_SIZE, sw.Elapsed.TotalSeconds));
            log.Add("sha256 = " + sha);
            if (sha == EXPECTED_SHA) log.Add("sha256 matches the supported XMI3001 dump (FW V0.0.7, build 20250818_141226)");
            else log.Add("NOTE: this dump is NOT the supported firmware version. patch-flash.js will refuse it. Keep it as a backup, do not flash anything.");
        }
        catch (Exception e) { log.Add("EXCEPTION: " + e.Message); }
        finally { try { W(new byte[] { 0x12 }); Thread.Sleep(20); W(new byte[] { 0x24 }); } catch { } }
        return log;
    }
}
'@
[MstarDump]::Run($Out, $Mask, [bool]$SinglePass) | ForEach-Object { $_ }
