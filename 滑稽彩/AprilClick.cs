using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Automation;

// Only track the launch label of the PCL process started by this run.
public class AprilClick {
    [StructLayout(LayoutKind.Sequential)] struct XY { public int x,y; }
    [StructLayout(LayoutKind.Sequential)] struct MouseInput {
        public int x,y;
        public uint data,flags,time;
        public UIntPtr info;
    }
    [StructLayout(LayoutKind.Sequential)] struct Input { public uint type; public MouseInput mouse; }
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(XY point);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flag);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out XY p);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] static extern uint SendInput(uint count, Input[] list, int size);
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

    public static bool Moved(Rect first, Rect now) {
        return !now.IsEmpty && (Math.Abs(first.X-now.X)>12 || Math.Abs(first.Y-now.Y)>12);
    }
    static bool Safe(IntPtr h, XY p) {
        return h!=IntPtr.Zero && GetForegroundWindow()==h &&
            GetAncestor(WindowFromPoint(p),2)==h &&
            GetAsyncKeyState(27)>=0 && GetAsyncKeyState(1)>=0 && GetAsyncKeyState(2)>=0;
    }
    static XY Center(Rect r) {
        return new XY { x=(int)(r.X+r.Width/2), y=(int)(r.Y+r.Height/2) };
    }
    static bool Track(Process proc) {
        IntPtr h=proc.MainWindowHandle;
        if(h==IntPtr.Zero || GetForegroundWindow()!=h) return false;
        AutomationElement root=AutomationElement.FromHandle(h);
        if(root.Current.ProcessId!=proc.Id) return false;
        Rect frame=root.Current.BoundingRectangle;
        var matches=root.FindAll(TreeScope.Descendants,new AndCondition(
            new PropertyCondition(AutomationElement.NameProperty,"启动游戏"),
            new PropertyCondition(AutomationElement.AutomationIdProperty,"LabText")));
        if(matches.Count!=1) return false;
        var label=matches[0];
        var info=label.Current;
        if(!info.IsEnabled || info.IsOffscreen || info.ProcessId!=proc.Id) return false;
        Rect first=info.BoundingRectangle;
        if(first.IsEmpty || first.Width<10 || first.Height<5 || !frame.Contains(first)) return false;
        XY target=Center(first);
        if(!Safe(h,target) || !SetCursorPos(target.x,target.y)) return false;
        var timer=Stopwatch.StartNew();
        while(timer.ElapsedMilliseconds<1800) {
            Thread.Sleep(20);
            XY actual;
            if(!GetCursorPos(out actual) || actual.x!=target.x || actual.y!=target.y ||
                !Safe(h,target) || proc.HasExited || root.Current.BoundingRectangle!=frame) return false;
            Rect pos=label.Current.BoundingRectangle;
            if(!Moved(first,pos)) continue;
            var current=label.Current;
            if(current.Name!="启动游戏" || current.IsOffscreen || !current.IsEnabled) return false;
            pos=label.Current.BoundingRectangle;
            if(!Moved(first,pos) || !frame.Contains(pos) || pos.Width<10 || pos.Height<5) return false;
            XY aim=Center(pos);
            if(!Safe(h,aim) || !SetCursorPos(aim.x,aim.y) || !Safe(h,aim) ||
                !GetCursorPos(out actual) || actual.x!=aim.x || actual.y!=aim.y) return false;
            Input[] pair=new Input[2];
            pair[0].mouse.flags=2; pair[1].mouse.flags=4;
            return SendInput(2,pair,Marshal.SizeOf(typeof(Input)))==2;
        }
        return false;
    }
    public static int Main(string[] args) {
        try {
            SetProcessDPIAware();
            using(var p=Process.GetProcessById(int.Parse(args[0]))) {
                if(!String.Equals(p.MainModule.FileName,args[1],StringComparison.OrdinalIgnoreCase)) return 1;
                return Track(p) ? 0 : 1;
            }
        } catch { return 1; }
    }
}
