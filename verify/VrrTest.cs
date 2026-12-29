// VrrTest.cs - fullscreen OpenGL frame pacer for VRR/LFC cadence testing
// Build: csc /target:winexe /out:VrrTest.exe VrrTest.cs /r:System.Windows.Forms.dll /r:System.Drawing.dll
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

static class Native
{
    [StructLayout(LayoutKind.Sequential)]
    public struct PIXELFORMATDESCRIPTOR
    {
        public ushort nSize, nVersion; public uint dwFlags; public byte iPixelType, cColorBits, cRedBits, cRedShift, cGreenBits, cGreenShift, cBlueBits, cBlueShift, cAlphaBits, cAlphaShift, cAccumBits, cAccumRedBits, cAccumGreenBits, cAccumBlueBits, cAccumAlphaBits, cDepthBits, cStencilBits, cAuxBuffers, iLayerType, bReserved; public uint dwLayerMask, dwVisibleMask, dwDamageMask;
    }
    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
    [DllImport("gdi32.dll")] public static extern int ChoosePixelFormat(IntPtr dc, ref PIXELFORMATDESCRIPTOR pfd);
    [DllImport("gdi32.dll")] public static extern bool SetPixelFormat(IntPtr dc, int pf, ref PIXELFORMATDESCRIPTOR pfd);
    [DllImport("gdi32.dll")] public static extern bool SwapBuffers(IntPtr dc);
    [DllImport("opengl32.dll")] public static extern IntPtr wglCreateContext(IntPtr dc);
    [DllImport("opengl32.dll")] public static extern bool wglMakeCurrent(IntPtr dc, IntPtr ctx);
    [DllImport("opengl32.dll")] public static extern IntPtr wglGetProcAddress(string name);
    [DllImport("opengl32.dll")] public static extern void glClearColor(float r, float g, float b, float a);
    [DllImport("opengl32.dll")] public static extern void glClear(uint mask);
    [DllImport("opengl32.dll")] public static extern void glViewport(int x, int y, int w, int h);
    [DllImport("opengl32.dll")] public static extern void glColor3f(float r, float g, float b);
    [DllImport("opengl32.dll")] public static extern void glBegin(uint mode);
    [DllImport("opengl32.dll")] public static extern void glVertex2f(float x, float y);
    [DllImport("opengl32.dll")] public static extern void glEnd();
    [DllImport("winmm.dll")] public static extern uint timeBeginPeriod(uint ms);
    [DllImport("winmm.dll")] public static extern uint timeEndPeriod(uint ms);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] public delegate int PFN_wglSwapIntervalEXT(int interval);
}

class VrrTest
{
    [STAThread]
    static void Main(string[] args)
    {
        string outPath = args.Length > 0 ? args[0] : "result.csv";
        double timeScale = args.Length > 1 ? double.Parse(args[1], System.Globalization.CultureInfo.InvariantCulture) : 1.0;
        // schedule: fps:seconds
        var sched = new List<double[]>();
        double[][] raw = new double[][] {
            new double[]{120,3}, new double[]{73.5,5}, new double[]{60,3}, new double[]{50,3},
            new double[]{48,5}, new double[]{47,6}, new double[]{44,6}, new double[]{41,6},
            new double[]{38,5}, new double[]{30,5}, new double[]{24,5}, new double[]{15,5}
        };
        if (args.Length > 2)
        {
            var list = new List<double[]>();
            foreach (var tok in args[2].Split(','))
            {
                var p = tok.Split(':');
                if (p.Length == 2) list.Add(new double[]{ double.Parse(p[0], System.Globalization.CultureInfo.InvariantCulture), double.Parse(p[1], System.Globalization.CultureInfo.InvariantCulture) });
            }
            if (list.Count > 0) raw = list.ToArray();
        }
        foreach (var r in raw) sched.Add(new double[]{ r[0], r[1] * timeScale });

        Native.timeBeginPeriod(1);
        var form = new Form();
        form.FormBorderStyle = FormBorderStyle.None;
        form.StartPosition = FormStartPosition.Manual;
        form.Bounds = Screen.PrimaryScreen.Bounds;
        form.TopMost = true;
        form.ShowInTaskbar = false;
        form.Text = "VrrTest";
        form.BackColor = Color.Black;
        form.Show();
        form.Activate();
        Application.DoEvents();

        IntPtr dc = Native.GetDC(form.Handle);
        var pfd = new Native.PIXELFORMATDESCRIPTOR();
        pfd.nSize = (ushort)Marshal.SizeOf(typeof(Native.PIXELFORMATDESCRIPTOR));
        pfd.nVersion = 1;
        pfd.dwFlags = 0x4 | 0x20 | 0x1; // DRAW_TO_WINDOW | SUPPORT_OPENGL | DOUBLEBUFFER
        pfd.iPixelType = 0; pfd.cColorBits = 32; pfd.cDepthBits = 24;
        int pf = Native.ChoosePixelFormat(dc, ref pfd);
        Native.SetPixelFormat(dc, pf, ref pfd);
        IntPtr ctx = Native.wglCreateContext(dc);
        Native.wglMakeCurrent(dc, ctx);

        int swapInterval = -1;
        try
        {
            IntPtr p = Native.wglGetProcAddress("wglSwapIntervalEXT");
            if (p != IntPtr.Zero)
            {
                var f = (Native.PFN_wglSwapIntervalEXT)Marshal.GetDelegateForFunctionPointer(p, typeof(Native.PFN_wglSwapIntervalEXT));
                swapInterval = f(1); // vsync on
            }
        }
        catch { }

        var sw = Stopwatch.StartNew();
        var sb = new StringBuilder();
        sb.AppendLine("seg,fps,frame,req_ms,t_before_swap_ms,t_after_swap_ms,dt_after_ms");
        double t0 = sw.Elapsed.TotalMilliseconds;
        var frameBase = 0;
        double prevAfter = -1;
        int W = form.Width, H = form.Height;
        Native.glViewport(0, 0, W, H);

        foreach (var seg in sched)
        {
            double fps = seg[0], dur = seg[1];
            double period = 1000.0 / fps;
            int frames = (int)Math.Round(dur * fps);
            double anchor = sw.Elapsed.TotalMilliseconds;
            for (int k = 0; k < frames; k++)
            {
                double target = anchor + k * period;
                while (true)
                {
                    double rem = target - sw.Elapsed.TotalMilliseconds;
                    if (rem <= 0.0) break;
                    if (rem > 1.6) Thread.Sleep(1);
                    else Thread.SpinWait(100);
                }
                Application.DoEvents();
                float phase = (float)((frameBase * 0.013) % 1.0);
                Native.glClearColor(0.02f + 0.05f * (float)Math.Sin(phase * 6.283), 0.02f, 0.06f, 1.0f);
                Native.glClear(0x4000);
                float x = -1.0f + 2.0f * (float)((frameBase * 0.013) % 1.0);
                Native.glColor3f(1f, 1f, 1f);
                Native.glBegin(0x0007);
                Native.glVertex2f(x - 0.02f, -0.8f); Native.glVertex2f(x + 0.02f, -0.8f);
                Native.glVertex2f(x + 0.02f, 0.8f); Native.glVertex2f(x - 0.02f, 0.8f);
                Native.glEnd();
                double tb = sw.Elapsed.TotalMilliseconds;
                Native.SwapBuffers(dc);
                double ta = sw.Elapsed.TotalMilliseconds;
                double dt = prevAfter < 0 ? 0 : (ta - prevAfter);
                prevAfter = ta;
                sb.AppendLine(string.Format(System.Globalization.CultureInfo.InvariantCulture,
                    "{0},{1},{2},{3:F3},{4:F3},{5:F3},{6:F3}", Array.IndexOf(sched.ToArray(), seg) + 1, fps, frameBase, period, tb, ta, dt));
                frameBase++;
            }
        }
        File.WriteAllText(outPath, sb.ToString());
        Native.wglMakeCurrent(IntPtr.Zero, IntPtr.Zero);
        Native.timeEndPeriod(1);
        form.Close();
    }
}
