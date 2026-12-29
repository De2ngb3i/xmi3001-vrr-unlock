using System;
using System.IO;
using System.Runtime.InteropServices;

class VBlankProbe
{
    [StructLayout(LayoutKind.Sequential)]
    struct D3DKMT_OPENADAPTERFROMHDC { public IntPtr hDc; public uint hAdapter; public ulong AdapterLuid0; public uint AdapterLuid1; public uint VidPnSourceId; }
    [StructLayout(LayoutKind.Sequential)]
    struct D3DKMT_WAITFORVERTICALBLANKEVENT { public uint hAdapter; public uint hDevice; public uint VidPnSourceId; public uint Reserved; }
    [DllImport("gdi32.dll")] static extern int D3DKMTOpenAdapterFromHdc(ref D3DKMT_OPENADAPTERFROMHDC p);
    [DllImport("gdi32.dll")] static extern int D3DKMTWaitForVerticalBlankEvent(ref D3DKMT_WAITFORVERTICALBLANKEVENT p);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool QueryPerformanceCounter(out long pc);
    [DllImport("kernel32.dll")] static extern bool QueryPerformanceFrequency(out long f);

    static void Main(string[] args)
    {
        double seconds = args.Length > 0 ? double.Parse(args[0], System.Globalization.CultureInfo.InvariantCulture) : 10.0;
        string outPath = args.Length > 1 ? args[1] : null;
        IntPtr hdc = GetDC(IntPtr.Zero);
        var oa = new D3DKMT_OPENADAPTERFROMHDC(); oa.hDc = hdc;
        int st = D3DKMTOpenAdapterFromHdc(ref oa);
        if (st != 0) { Console.WriteLine("OpenAdapterFromHdc st=0x" + st.ToString("X8")); return; }
        var w = new D3DKMT_WAITFORVERTICALBLANKEVENT(); w.hAdapter = oa.hAdapter; w.hDevice = 0; w.VidPnSourceId = 0;
        long freq; QueryPerformanceFrequency(out freq);
        var sw = System.Diagnostics.Stopwatch.StartNew();
        StreamWriter fw = outPath != null ? new StreamWriter(outPath) : null;
        if (fw != null) fw.WriteLine("t_ms,interval_ms");
        long last = 0; int n = 0;
        while (sw.Elapsed.TotalSeconds < seconds)
        {
            int r = D3DKMTWaitForVerticalBlankEvent(ref w);
            if (r != 0) { Console.WriteLine("WaitVBlank st=0x" + r.ToString("X8")); break; }
            long pc; QueryPerformanceCounter(out pc);
            double t = (pc - 0) / (double)freq; // absolute-ish; use sw instead
            double ts = sw.Elapsed.TotalMilliseconds;
            if (last != 0)
            {
                double dt = (pc - last) * 1000.0 / freq;
                if (fw != null) fw.WriteLine(string.Format(System.Globalization.CultureInfo.InvariantCulture, "{0:F3},{1:F3}", ts, dt));
                n++;
            }
            last = pc;
        }
        if (fw != null) { fw.Close(); }
        Console.WriteLine("events=" + n);
    }
}
