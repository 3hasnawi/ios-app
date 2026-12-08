param([string]$Executable,[string]$Image)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PayrollFrame {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct Monitor { public int Size; public Rect Bounds, Work; public int Flags; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr h, uint flag);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern bool GetMonitorInfo(IntPtr h, ref Monitor m);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr h, int cmd);
    [DllImport("user32.dll",EntryPoint="GetWindowLongW")] public static extern int GetWindowStyle(IntPtr h,int index);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern int GetMenuItemCount(IntPtr menu);
    [DllImport("user32.dll")] static extern uint GetMenuItemID(IntPtr menu, int index);
    [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(uint processId);
    [DllImport("user32.dll")] static extern bool GetMenuItemRect(IntPtr window, IntPtr menu, uint index, out Rect bounds);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
    public static bool SelectTrayLogout(uint expectedProcess) {
        IntPtr popup=IntPtr.Zero;
        while ((popup=FindWindowEx(IntPtr.Zero,popup,"#32768",null))!=IntPtr.Zero) {
            uint pid;
            GetWindowThreadProcessId(popup,out pid);
            if (pid!=expectedProcess || !IsWindowVisible(popup)) continue;
            // Native TrackPopupMenuEx menus expose their HMENU, even on hosts without a UIA menu provider.
            IntPtr menu=SendMessage(popup,0x01E1,IntPtr.Zero,IntPtr.Zero);
            if (GetMenuItemCount(menu)!=2 || GetMenuItemID(menu,1)!=2) continue;
            Rect bounds;
            if (!GetMenuItemRect(IntPtr.Zero,menu,1,out bounds)) continue;
            if (!SetCursorPos((bounds.Left+bounds.Right)/2,(bounds.Top+bounds.Bottom)/2)) continue;
            mouse_event(0x0002,0,0,0,UIntPtr.Zero);
            mouse_event(0x0004,0,0,0,UIntPtr.Zero);
            return true;
        }
        return false;
    }
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr other, int x, int y, int w, int height, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h,int message,IntPtr w,IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
    [StructLayout(LayoutKind.Sequential)] public struct Pixel { public int X, Y; }
    [DllImport("user32.dll")] static extern bool ScreenToClient(IntPtr h,ref Pixel point);
    public static void PressMax(IntPtr h,int x,int y) {
        SendMessage(h,0xa1,new IntPtr(9),new IntPtr((y << 16) | (x & 0xffff)));
    }
    public static void ReleaseAt(IntPtr h,int x,int y) {
        Pixel p=new Pixel{X=x,Y=y};
        if(!ScreenToClient(h,ref p))throw new InvalidOperationException("ScreenToClient");
        SendMessage(h,0x202,IntPtr.Zero,new IntPtr((p.Y << 16) | (p.X & 0xffff)));
    }
    public static int Hit(IntPtr h, int x, int y) {
        return SendMessage(h,0x84,IntPtr.Zero,new IntPtr((y << 16) | (x & 0xffff))).ToInt32();
    }
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
}
'@
$oldDpi = [PayrollFrame]::SetThreadDpiAwarenessContext([IntPtr]::new(-4))
$p = Start-Process $Executable -PassThru
try {
    for ($i=0; $i -lt 100; $i++) {
        $p.Refresh()
        if ($p.MainWindowHandle -ne 0) { break }
        Start-Sleep -Milliseconds 100
    }
    $h=$p.MainWindowHandle
    if ($h -eq 0) { throw 'Missing native application window' }
    Start-Sleep -Milliseconds 600
    $r=[PayrollFrame+Rect]::new()
    $m=[PayrollFrame+Monitor]::new()
    $m.Size=[Runtime.InteropServices.Marshal]::SizeOf([type][PayrollFrame+Monitor])
    if (![PayrollFrame]::GetMonitorInfo([PayrollFrame]::MonitorFromWindow($h,2),[ref]$m) -or ![PayrollFrame]::GetWindowRect($h,[ref]$r)) { throw 'Missing frame geometry' }
    if ($r.Left -lt $m.Work.Left -or $r.Right -gt $m.Work.Right -or $r.Top -lt $m.Work.Top -or $r.Bottom -gt $m.Work.Bottom) { throw 'The initial window extends beyond the work area' }
    $aw=$m.Work.Right-$m.Work.Left; $ah=$m.Work.Bottom-$m.Work.Top
    $scale=[PayrollFrame]::GetDpiForWindow($h)/96.0
    $expectedW=[Math]::Min($aw,[Math]::Max([Math]::Round($aw*0.81),[Math]::Ceiling(540*$scale)))
    $expectedH=[Math]::Min($ah,[Math]::Max([Math]::Round($ah*0.905),[Math]::Ceiling(360*$scale)))
    if ([Math]::Abs($r.Right-$r.Left-$expectedW) -gt 1 -or [Math]::Abs($r.Bottom-$r.Top-$expectedH) -gt 1) {
        throw 'Main window did not open at the expected proportion of the monitor work area'
    }
    if ([Math]::Abs(($r.Left-$m.Work.Left)-($m.Work.Right-$r.Right)) -gt 1 -or
        [Math]::Abs(($r.Top-$m.Work.Top)-($m.Work.Bottom-$r.Bottom)) -gt 1) {
        throw 'Main window did not open centered within its monitor work area'
    }
    # Emulate a restored frame larger than its monitor, then notify the application.
    [void][PayrollFrame]::SetWindowPos($h,[IntPtr]::Zero,($m.Work.Left-100),($m.Work.Top-60),($aw+200),($ah+120),0x14)
    [void][PayrollFrame]::SendMessage($h,0x001A,[IntPtr]::new(47),[IntPtr]::Zero)
    Start-Sleep -Milliseconds 400
    [void][PayrollFrame]::GetWindowRect($h,[ref]$r)
    if ($r.Left -lt $m.Work.Left -or $r.Right -gt $m.Work.Right -or $r.Top -lt $m.Work.Top -or $r.Bottom -gt $m.Work.Bottom) { throw 'Oversize frame did not fit the monitor' }
    $style=[PayrollFrame]::GetWindowStyle($h,-16)
    $controls=0x00C70000  # WS_CAPTION, WS_THICKFRAME, WS_MINIMIZEBOX and WS_MAXIMIZEBOX
    if (($style -band $controls) -ne $controls) { throw 'Missing native resize or caption controls' }
    foreach ($state in 6,3,9) {
        [void][PayrollFrame]::ShowWindowAsync($h,$state)
        Start-Sleep -Milliseconds 400
        if (([PayrollFrame]::IsIconic($h) -ne ($state -eq 6)) -or ([PayrollFrame]::IsZoomed($h) -ne ($state -eq 3))) { throw "Failed native window state $state" }
    }
    $w=[Math]::Min(940,$m.Work.Right-$m.Work.Left); $height=[Math]::Min(630,$m.Work.Bottom-$m.Work.Top)
    if (![PayrollFrame]::SetWindowPos($h,[IntPtr]::Zero,$m.Work.Left,$m.Work.Top,$w,$height,0x14)) { throw 'Resize failed' }
    Start-Sleep -Milliseconds 300
    [void][PayrollFrame]::GetWindowRect($h,[ref]$r)
    if ($r.Right-$r.Left -ne $w -or $r.Bottom-$r.Top -ne $height) { throw 'The window does not accept a custom size' }
    function Test-FrameHit([int]$x,[int]$y,[int]$expected) {
        $actual=[PayrollFrame]::Hit($h,$x,$y)
        if ($actual -ne $expected) { throw "Frame at ($x,$y) returned $actual instead of $expected" }
    }
    $inset=[int][Math]::Ceiling(5 * [PayrollFrame]::GetDpiForWindow($h) / 96.0)
    $left=$r.Left+$inset; $right=$r.Right-1-$inset
    $top=$r.Top+$inset; $bottom=$r.Bottom-1-$inset
    $middleX=($left+$right)/2; $middleY=($top+$bottom)/2
    Test-FrameHit $left $top 13
    Test-FrameHit $right $top 14
    Test-FrameHit $left $bottom 16
    Test-FrameHit $right $bottom 17
    Test-FrameHit $left $middleY 10
    Test-FrameHit $right $middleY 11
    Test-FrameHit $middleX $top 12
    Test-FrameHit $middleX $bottom 15
    $root=[System.Windows.Automation.AutomationElement]::FromHandle($h)
    $match=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,'FrameMaximize')
    $maximize=$root.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$match)
    if (!$maximize) { throw 'Missing maximize button in the title bar' }
    $box=$maximize.Current.BoundingRectangle
    Test-FrameHit ($box.Left+$box.Width/2) ($box.Top+$box.Height/2) 9
    Test-FrameHit $middleX ($box.Top+$box.Height/2) 2
    function Click-Maximum([bool]$inside,[bool]$expected) {
        $box=$maximize.Current.BoundingRectangle
        $x=[int]($box.Left+$box.Width/2); $y=[int]($box.Top+$box.Height/2)
        Test-FrameHit $x $y 9
        $before=[PayrollFrame]::IsZoomed($h)
        [PayrollFrame]::PressMax($h,$x,$y)
        if ([PayrollFrame]::IsZoomed($h) -ne $before) { throw 'Maximize acted before release' }
        if (!$inside) { $x=[int]($box.Right+12) }
        [PayrollFrame]::ReleaseAt($h,$x,$y)
        Start-Sleep -Milliseconds 300
        if ([PayrollFrame]::IsZoomed($h) -ne $expected) { throw 'Maximize/restore click did not produce the expected state' }
    }
    Click-Maximum $false $false
    Click-Maximum $true $true
    Click-Maximum $true $false
    $restored=[PayrollFrame+Rect]::new()
    [void][PayrollFrame]::GetWindowRect($h,[ref]$restored)
    if ($restored.Left -ne $r.Left -or $restored.Top -ne $r.Top -or $restored.Right -ne $r.Right -or $restored.Bottom -ne $r.Bottom) { throw 'Restore did not return to previous window bounds' }
    $bmp=[Drawing.Bitmap]::new($w,$height)
    $graphics=[Drawing.Graphics]::FromImage($bmp)
    $dc=$graphics.GetHdc()
    try {if (![PayrollFrame]::PrintWindow($h,$dc,2)) {throw 'Native frame capture failed'}} finally {$graphics.ReleaseHdc($dc);$graphics.Dispose()}
    try {$bmp.Save($Image,[Drawing.Imaging.ImageFormat]::Png)} finally {$bmp.Dispose()}
    function Invoke-Caption([string]$id) {
        $condition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,$id)
        $button=$root.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$condition)
        $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    }
    Invoke-Caption 'FrameMinimize'
    Start-Sleep -Milliseconds 300
    if (![PayrollFrame]::IsIconic($h)) { throw 'Minimize button did not minimize' }
    # Launching again restores the minimized original and the second process exits.
    $second=Start-Process $Executable -PassThru
    try {
        if (!$second.WaitForExit(10000) -or $second.ExitCode -ne 0) { throw 'Second launch did not hand off to the original window' }
        if ($p.HasExited -or [PayrollFrame]::IsIconic($h)) { throw 'Original window was not restored' }
    } finally { if (!$second.HasExited) { $second.Kill() }; $second.Dispose() }

    function Invoke-TrayLogout {
        # Exercise the real menu independently of Explorer's hidden-icons setting.
        [void][PayrollFrame]::AllowSetForegroundWindow($p.Id)
        if (![PayrollFrame]::PostMessage($h,0x8002,[IntPtr]::new(-1),[IntPtr]::new(0x1007b))) { throw 'Tray callback failed' }
        for ($i=0; $i -lt 50; $i++) {
            if ([PayrollFrame]::SelectTrayLogout($p.Id)) {
                if (!$p.WaitForExit(10000)) { throw "Tray logout did not close process $($p.Id) (visible: $([PayrollFrame]::IsWindowVisible($h)))" }
                if ($p.ExitCode -ne 0) { throw "Tray logout exited with code $($p.ExitCode)" }
                return
            }
            Start-Sleep -Milliseconds 100
        }
        throw 'Missing notification area menu'
    }
    function Wait-Visible([bool]$expected) {
        for ($i=0; $i -lt 50; $i++) {
            if ($p.HasExited) { throw 'Closing to the notification area terminated the process' }
            if ([PayrollFrame]::IsWindowVisible($h) -eq $expected -and (!$expected -or ![PayrollFrame]::IsIconic($h))) { return }
            Start-Sleep -Milliseconds 100
        }
        throw "Window visibility did not become $expected"
    }

    Invoke-Caption 'FrameClose'
    Wait-Visible $false
    $second=Start-Process $Executable -PassThru
    try {
        if (!$second.WaitForExit(10000) -or $second.ExitCode -ne 0) { throw 'Shortcut did not restore background instance' }
        Wait-Visible $true
    } finally { if (!$second.HasExited) { $second.Kill() }; $second.Dispose() }
    Invoke-Caption 'FrameClose'
    Wait-Visible $false
    [void][PayrollFrame]::PostMessage($h,0x8002,[IntPtr]::Zero,[IntPtr]::new(0x10400))
    Wait-Visible $true
    if ([PayrollFrame]::IsIconic($h)) { throw 'Tray activation left the window minimized' }

    # Keep a non-owning handle alive to reproduce the stale named-object case.
    $observer=[Threading.Mutex]::OpenExisting('Local\AnbarPayroll.Desktop')
    try {
        Invoke-Caption 'FrameClose'
        Wait-Visible $false
        Invoke-TrayLogout
        $p=Start-Process $Executable -PassThru
        for ($i=0; $i -lt 100; $i++) {
            $p.Refresh()
            if ($p.HasExited -or $p.MainWindowHandle -ne 0) { break }
            Start-Sleep -Milliseconds 100
        }
        if ($p.HasExited -or $p.MainWindowHandle -eq 0) { throw 'Application did not reopen after closing' }
        $ownsMutex=$false
        try {
            try { $ownsMutex=$observer.WaitOne(0) }
            catch [Threading.AbandonedMutexException] { $ownsMutex=$true }
            if ($ownsMutex) { throw 'Reopened application did not own the instance mutex' }
        } finally { if ($ownsMutex) { $observer.ReleaseMutex() } }
        $h=$p.MainWindowHandle
        Invoke-TrayLogout
    } finally { $observer.Dispose() }
} finally {
    if (!$p.HasExited) { $p.Kill() }
    [void][PayrollFrame]::SetThreadDpiAwarenessContext($oldDpi)
}
