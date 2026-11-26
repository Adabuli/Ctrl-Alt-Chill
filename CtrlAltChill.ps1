param([switch]$Test)
# =====================================================================
#  Ctrl-Alt-Chill v6  —— 久坐休息提醒（适合所有长时间坐着办公的人）
#  - 界面沿用 v3：圆角提醒窗口 + 全屏休息（随机壁纸 / 视频跟练 / 多屏幕）
#  - 开会可推迟（次数不限）或跳过本次；全程静音
#  - 休息界面「有急事提前结束」按钮（替代原来的快捷键）
#  - 托盘图标：绿色「歇」字；双击打开设置窗口
#  - 所有设置都在设置窗口里改，保存在同文件夹的 config.json
# =====================================================================

$script:Version  = 'v6'
$script:TestMode = [bool]$Test

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$AppDir = $PSScriptRoot
if (-not $AppDir) { $AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:ScriptPath = Join-Path $AppDir 'CtrlAltChill.ps1'
$script:ConfigPath = Join-Path $AppDir 'config.json'
$script:LogPath    = Join-Path $AppDir 'ctrlaltchill.log'
$script:WallDir    = Join-Path $AppDir 'wallpapers'
$script:VideoDir   = Join-Path $AppDir 'videos'
$script:StartupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Ctrl-Alt-Chill.lnk'
foreach ($d in @($script:WallDir, $script:VideoDir)) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

function Write-Log([string]$msg) {
    try { Add-Content -Path $script:LogPath -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) -Encoding UTF8 } catch { }
}

# ---------- 只允许运行一个实例 ----------
$createdNew = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Local\CtrlAltChill', [ref]$createdNew)
if (-not $createdNew) {
    [System.Windows.Forms.MessageBox]::Show('Ctrl-Alt-Chill 已经在运行（见屏幕右下角托盘里的绿色「歇」字图标）。', 'Ctrl-Alt-Chill') | Out-Null
    return
}

# ---------- 系统接口：空闲检测 / 高清显示 / 共享屏幕隐藏 ----------
$script:IdleOk = $true
try {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class SurIdleInfo {
    [StructLayout(LayoutKind.Sequential)]
    struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    [DllImport("user32.dll")]
    static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
    public static double IdleSeconds() {
        LASTINPUTINFO l = new LASTINPUTINFO();
        l.cbSize = (uint)Marshal.SizeOf(l);
        if (!GetLastInputInfo(ref l)) return 0;
        return unchecked((uint)Environment.TickCount - l.dwTime) / 1000.0;
    }
}
"@
} catch { $script:IdleOk = $false }

$script:NativeOk = $true
try {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class CacNative {
    [DllImport("user32.dll")]
    public static extern bool SetWindowDisplayAffinity(IntPtr hWnd, uint dwAffinity);
    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();
}
"@
} catch { $script:NativeOk = $false; Write-Log ('系统接口加载失败: ' + $_.Exception.Message) }

# 高清显示：避免 125% / 150% 缩放时界面发虚
if ($script:NativeOk) { try { [void][CacNative]::SetProcessDPIAware() } catch { } }

function Get-IdleSeconds {
    if (-not $script:IdleOk) { return 0 }
    try { return [SurIdleInfo]::IdleSeconds() } catch { return 0 }
}

# ---------- 默认设置 ----------
$script:DefaultQuotes = @(
    '上辈子作恶多端，这辈子熬夜加班。',
    '如果坐牢有平替，那一定是坐班。',
    '椅子说：你再不起来，我们就要长在一起了。',
    '工资还没涨，腰围先涨了。',
    '起来走两步，Excel 不会跑，Bug 也不会。',
    '你不动，体检报告就会替你动。',
    '颈椎正在报警，请立即起身配合调查。',
    '人生就像电脑，坐太久也会卡死。',
    '屁股已经坐出你的形状了，换个姿势吧。',
    '会议可以推迟，腰间盘突出可不会。',
    '坐如钟是古人说的，古人不用加班。',
    '喝口水、伸个懒腰，五分钟后又是一条好汉。',
    '你的显示器也想歇会儿，它看你看累了。',
    '最好的药叫"起来动一动"，还不用挂号。',
    '别让你的脊椎弯成业绩下滑的曲线。',
    '你和退休之间，只差一副好腰。',
    '椅子已读不回，请先离开它五分钟。',
    '摸鱼伤心，久坐伤身。起来合法摸鱼五分钟。',
    '老板画的饼吃不饱，先起来接杯水。',
    '打工人的腰，是打工人最后的倔强。',
    '今日份的你，比椅子还像椅子。',
    '再坐下去，你就要被系统识别为家具了。'
)
$script:DefaultTips = @(
    '站起来，双脚与肩同宽，慢慢做几次深呼吸。',
    '肩膀向后、向下缓慢绕圈 10 次，放松肩颈。',
    '头缓慢向左侧倾，停 10 秒；再换右侧。动作要轻柔。',
    '双手叉腰，身体缓慢向左、向右转动，放松腰背。',
    '双手向上伸直，整个人向上拉伸，保持 10 秒。',
    '双手在背后交握，挺胸，肩胛骨向中间夹紧，保持 10 秒。',
    '踮起脚尖再放下，重复 15 次，促进腿部血液循环。',
    '看向窗外远处 20 秒，让眼睛也休息一下。',
    '去接杯水，走动一下。'
)

function New-DefaultConfig {
    return [ordered]@{
        WorkStart            = '09:00'
        WorkEnd              = '18:00'
        IntervalMinutes      = 60
        LunchEnabled         = $true
        LunchStart           = '11:30'
        LunchEnd             = '13:00'
        WorkDays             = @(1, 2, 3, 4, 5)
        BreakMinutes         = 5
        WarnSeconds          = 60
        IdleSkipMinutes      = 5
        HideWhenSharing      = $true
        UseWindowsWallpapers = $true
        VideoMuted           = $true
        Quotes               = $script:DefaultQuotes
        Tips                 = $script:DefaultTips
    }
}

function Load-Config {
    $c = New-DefaultConfig
    if (Test-Path $script:ConfigPath) {
        try {
            $j = Get-Content -Path $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($c.Contains($p.Name)) { $c[$p.Name] = $p.Value } }
        } catch { Write-Log ('读取 config.json 失败，使用默认设置: ' + $_.Exception.Message) }
    }
    $c.WorkDays = @(@($c.WorkDays) | ForEach-Object { [int]$_ })
    $c.Quotes   = @(@($c.Quotes) | Where-Object { $_ -and "$_".Trim() })
    $c.Tips     = @(@($c.Tips) | Where-Object { $_ -and "$_".Trim() })
    if ($c.Quotes.Count -eq 0) { $c.Quotes = $script:DefaultQuotes }
    if ($c.Tips.Count -eq 0)   { $c.Tips = $script:DefaultTips }
    return $c
}

function Save-Config($c) {
    try {
        $json = $c | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText($script:ConfigPath, $json, (New-Object System.Text.UTF8Encoding($false)))
        return $true
    } catch { Write-Log ('保存设置失败: ' + $_.Exception.Message); return $false }
}

function Copy-Config($c) {
    $n = [ordered]@{}
    foreach ($k in $c.Keys) { $n[$k] = $c[$k] }
    return $n
}

function Set-Autostart([bool]$on) {
    try {
        if ($on) {
            $ws = New-Object -ComObject WScript.Shell
            $sc = $ws.CreateShortcut($script:StartupLnk)
            # 通过 VBS 静默启动，不会出现 PowerShell 黑框
            $sc.TargetPath       = Join-Path $env:WINDIR 'System32\wscript.exe'
            $sc.Arguments        = '"' + (Join-Path $AppDir 'Start-CtrlAltChill.vbs') + '"'
            $sc.WorkingDirectory = $AppDir
            $sc.WindowStyle      = 7
            $sc.Save()
        } elseif (Test-Path $script:StartupLnk) {
            Remove-Item $script:StartupLnk -Force
        }
        return $true
    } catch { Write-Log ('设置开机启动失败: ' + $_.Exception.Message); return $false }
}

# ---------- 时间规则 ----------
function ConvertTo-TOD([string]$s) { return [TimeSpan]::Parse($s) }

function Get-ReminderTimes($c) {
    # 从「上班时间 + 间隔」开始，到下班前为止；落在午休时段（含两端）的跳过
    $s  = ConvertTo-TOD $c.WorkStart
    $e  = ConvertTo-TOD $c.WorkEnd
    $iv = [TimeSpan]::FromMinutes([Math]::Max(5, [int]$c.IntervalMinutes))
    $ls = ConvertTo-TOD $c.LunchStart
    $le = ConvertTo-TOD $c.LunchEnd
    $t = $s + $iv
    while ($t -lt $e) {
        if (-not ($c.LunchEnabled -and $t -ge $ls -and $t -le $le)) { $t }
        $t = $t + $iv
    }
}

function Test-WorkTime([datetime]$t) {
    $c = $script:C
    if (@($c.WorkDays) -notcontains [int]$t.DayOfWeek) { return $false }
    $tod = $t.TimeOfDay
    if ($tod -lt (ConvertTo-TOD $c.WorkStart) -or $tod -ge (ConvertTo-TOD $c.WorkEnd)) { return $false }
    if ($c.LunchEnabled -and $tod -ge (ConvertTo-TOD $c.LunchStart) -and $tod -lt (ConvertTo-TOD $c.LunchEnd)) { return $false }
    return $true
}

function Get-NextDue([datetime]$from) {
    $times = @(Get-ReminderTimes $script:C)
    for ($d = 0; $d -lt 10; $d++) {
        $day = $from.Date.AddDays($d)
        if (@($script:C.WorkDays) -notcontains [int]$day.DayOfWeek) { continue }
        foreach ($t in $times) {
            $dt = $day.Add($t)
            if ($dt -gt $from) { return $dt }
        }
    }
    return $from.AddDays(1)
}

function Format-Due([datetime]$dt) {
    if ($dt.Date -eq (Get-Date).Date) { return $dt.ToString('HH:mm') }
    return $dt.ToString('MM-dd HH:mm')
}

# ---------- 随机素材 ----------
function Get-RandomItem($list) {
    $arr = @($list)
    if ($arr.Count -eq 0) { return $null }
    return $arr[(Get-Random -Maximum $arr.Count)]
}
function Get-MediaFiles([string]$dir, [string[]]$exts) {
    if (-not $dir -or -not (Test-Path $dir)) { return @() }
    return @(Get-ChildItem -Path $dir -File -Recurse -ErrorAction SilentlyContinue |
             Where-Object { $exts -contains $_.Extension.ToLower() })
}
$script:ImgExts = @('.jpg', '.jpeg', '.png', '.bmp')
$script:VidExts = @('.mp4', '.wmv', '.avi')
function Get-RandomWallpaper {
    $files = Get-MediaFiles $script:WallDir $script:ImgExts
    if ($files.Count -eq 0 -and $script:C.UseWindowsWallpapers) {
        $files = Get-MediaFiles (Join-Path $env:WINDIR 'Web\Wallpaper') $script:ImgExts
    }
    $f = Get-RandomItem $files
    if ($f) { return $f.FullName }
    return $null
}
function Get-RandomVideo {
    $f = Get-RandomItem (Get-MediaFiles $script:VideoDir $script:VidExts)
    if ($f) { return $f.FullName }
    return $null
}
function New-Color([string]$hex) {
    return [System.Windows.Media.Color]([System.Windows.Media.ColorConverter]::ConvertFromString($hex))
}
function New-Brush([string]$hex) {
    $b = New-Object System.Windows.Media.SolidColorBrush((New-Color $hex))
    $b.Freeze()
    return $b
}
function New-BackgroundBrush([string]$path) {
    if ($path) {
        try {
            $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
            $bmp.BeginInit()
            $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bmp.DecodePixelWidth = 1920
            $bmp.UriSource = New-Object System.Uri($path)
            $bmp.EndInit()
            $bmp.Freeze()
            $b = New-Object System.Windows.Media.ImageBrush($bmp)
            $b.Stretch = [System.Windows.Media.Stretch]::UniformToFill
            return $b
        } catch { }
    }
    # 没有图片时：随机柔和渐变（绿色系，护眼）
    $palettes = @(
        @('#2F4F3A', '#6B9A76'),
        @('#24423F', '#5A8F86'),
        @('#3B4A36', '#8A9F68'),
        @('#33463F', '#7FA38C')
    )
    $p = $palettes[(Get-Random -Maximum $palettes.Count)]
    return New-Object System.Windows.Media.LinearGradientBrush((New-Color $p[0]), (New-Color $p[1]), 45.0)
}

# ---------- 托盘图标：绿色「歇」 ----------
function New-AppIcon {
    $bmp = New-Object System.Drawing.Bitmap 64, 64
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.Clear([System.Drawing.Color]::Transparent)
    $br = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(76, 153, 110))
    $g.FillEllipse($br, 1, 1, 62, 62)
    $font = New-Object System.Drawing.Font('Microsoft YaHei UI', 36, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $g.DrawString('歇', $font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF(0, 2, 64, 64)), $sf)
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
$script:AppIcon = New-AppIcon
$script:WpfIcon = $null
try {
    $script:WpfIcon = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($script:AppIcon.Handle,
        [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
} catch { }

# ---------- 共享屏幕 / 录屏时对别人隐藏窗口 ----------
function Protect-Window($w) {
    if ($script:WpfIcon) { try { $w.Icon = $script:WpfIcon } catch { } }
    if (-not $script:C.HideWhenSharing -or -not $script:NativeOk) { return }
    $w.Add_SourceInitialized({
        param($s, $e)
        try {
            $h = (New-Object System.Windows.Interop.WindowInteropHelper($s)).Handle
            # 0x11 = 截屏/共享时完全看不到（Win10 2004+）；不支持则退回 0x01（显示为黑块）
            if (-not [CacNative]::SetWindowDisplayAffinity($h, 0x11)) { [void][CacNative]::SetWindowDisplayAffinity($h, 0x01) }
        } catch { }
    })
}

# ---------- 共用按钮样式（v3） ----------
$ButtonStyleBody = @'
  <Style x:Key="Btn" TargetType="Button">
    <Setter Property="Margin" Value="0,0,10,10"/>
    <Setter Property="Padding" Value="18,9"/>
    <Setter Property="FontSize" Value="14"/>
    <Setter Property="Foreground" Value="#2F4F3A"/>
    <Setter Property="Background" Value="#E1EBDC"/>
    <Setter Property="BorderBrush" Value="Transparent"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="Bd" CornerRadius="8" Background="{TemplateBinding Background}"
                  BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="2"
                  Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="Bd" Property="Opacity" Value="0.85"/>
            </Trigger>
            <Trigger Property="IsKeyboardFocused" Value="True">
              <Setter TargetName="Bd" Property="BorderBrush" Value="#5E8C6A"/>
            </Trigger>
            <Trigger Property="IsEnabled" Value="False">
              <Setter TargetName="Bd" Property="Opacity" Value="0.4"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="BtnPrimary" TargetType="Button" BasedOn="{StaticResource Btn}">
    <Setter Property="Background" Value="#5E8C6A"/>
    <Setter Property="Foreground" Value="White"/>
  </Style>
  <Style x:Key="BtnGlass" TargetType="Button" BasedOn="{StaticResource Btn}">
    <Setter Property="Background" Value="#33FFFFFF"/>
    <Setter Property="Foreground" Value="White"/>
  </Style>
'@

function New-XamlWindow([string]$xaml) {
    $xaml = $xaml.Replace('<!--STYLES-->', "<Window.Resources>$ButtonStyleBody</Window.Resources>")
    $xaml = $xaml.Replace('<!--BTNSTYLES-->', $ButtonStyleBody)
    return [System.Windows.Markup.XamlReader]::Parse($xaml)
}

# ---------- 提醒窗口（v3：倒计时 + 推迟 / 跳过） ----------
$WarnXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Ctrl-Alt-Chill" Width="640" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" Topmost="True" ShowInTaskbar="True"
        WindowStartupLocation="CenterScreen" FontFamily="Microsoft YaHei UI"
        UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <!--STYLES-->
  <Border CornerRadius="16" Background="#F4F8F1" BorderBrush="#C9DCC3" BorderThickness="1" Margin="18">
    <Border.Effect>
      <DropShadowEffect BlurRadius="22" ShadowDepth="2" Opacity="0.28"/>
    </Border.Effect>
    <StackPanel Margin="30,24,30,18">
      <TextBlock Text="休息时间到" FontSize="14" FontWeight="SemiBold" Foreground="#5E8C6A"/>
      <TextBlock x:Name="Quote" FontSize="24" FontWeight="Bold" Foreground="#2F4F3A"
                 TextWrapping="Wrap" Margin="0,10,0,0"/>
      <TextBlock x:Name="Msg" FontSize="14" Foreground="#5A6B5D" TextWrapping="Wrap" Margin="0,14,0,0"/>
      <TextBlock x:Name="Countdown" FontSize="16" FontWeight="SemiBold" Foreground="#B5733F" Margin="0,10,0,0"/>
      <TextBlock x:Name="Info" FontSize="12" Foreground="#8A9A8C" Margin="0,4,0,0"/>
      <WrapPanel x:Name="Buttons" Margin="0,18,0,0">
        <Button x:Name="BtnStart" Content="现在就休息" Tag="start" Style="{StaticResource BtnPrimary}"/>
      </WrapPanel>
    </StackPanel>
  </Border>
</Window>
'@

function Show-Warning {
    $c = $script:C
    $warnSec = [int]$c.WarnSeconds
    if ($script:TestMode) { $warnSec = 15 }
    $breakText = "$($c.BreakMinutes) 分钟"
    if ($script:TestMode) { $breakText = '30 秒' }

    $w = New-XamlWindow $WarnXaml
    Protect-Window $w
    $script:W = @{ Win = $w; Left = $warnSec; Result = 'skip'; Timer = $null; Cd = $w.FindName('Countdown') }
    $w.FindName('Quote').Text = Get-RandomItem $c.Quotes
    if ($warnSec -gt 0) {
        $script:W.Result = 'start'
        $w.FindName('Msg').Text = "倒计时结束后自动进入 $breakText 休息。正在开重要会议的话，可以推迟或跳过本次。"
        $script:W.Cd.Text = "$warnSec 秒后开始休息"
    } else {
        $w.FindName('Msg').Text = "起来休息 $breakText 吧。正在开重要会议的话，可以推迟或跳过本次。"
        $script:W.Cd.Text = '选一个吧（不会自动开始）'
    }
    $info = $w.FindName('Info')
    if ($script:SnoozeCount -gt 0) { $info.Text = "本次已推迟 $($script:SnoozeCount) 次" } else { $info.Text = '' }

    $click = {
        param($sender, $e)
        $script:W.Result = [string]$sender.Tag
        $script:W.Win.Close()
    }
    $panel = $w.FindName('Buttons')
    $btnStyle = $w.FindResource('Btn')
    foreach ($m in @(10, 30)) {
        $b = New-Object System.Windows.Controls.Button
        $b.Content = "推迟 $m 分钟"
        $b.Tag = "snooze:$m"
        $b.Style = $btnStyle
        $b.Add_Click($click)
        [void]$panel.Children.Add($b)
    }
    $skip = New-Object System.Windows.Controls.Button
    $skip.Content = '跳过本次'
    $skip.Tag = 'skip'
    $skip.Style = $btnStyle
    $skip.Add_Click($click)
    [void]$panel.Children.Add($skip)
    $w.FindName('BtnStart').Add_Click($click)

    # 窗口可拖动
    $w.Add_MouseLeftButtonDown({ param($s, $e) try { $s.DragMove() } catch { } })

    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromSeconds(1)
    $t.Add_Tick({
        $s = $script:W
        $s.Win.Topmost = $true
        if ($s.Left -le 0) { return }
        $s.Left = $s.Left - 1
        if ($s.Left -le 0) {
            $s.Timer.Stop()
            $s.Result = 'start'
            $s.Win.Close()
        } else {
            $s.Cd.Text = "$($s.Left) 秒后开始休息"
        }
    })
    $script:W.Timer = $t
    $w.Add_Closed({ $script:W.Timer.Stop() })
    $w.Add_ContentRendered({ param($s, $e) $s.Activate() | Out-Null })
    $t.Start()
    [void]$w.ShowDialog()
    $t.Stop()
    return [string]$script:W.Result
}

# ---------- 全屏休息（v3） ----------
$BreakXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="休息中" WindowStyle="None" ResizeMode="NoResize" Topmost="True"
        ShowInTaskbar="False" Background="#1E3328" FontFamily="Microsoft YaHei UI"
        UseLayoutRounding="True">
  <!--STYLES-->
  <Grid>
    <Rectangle x:Name="Bg"/>
    <Rectangle>
      <Rectangle.Fill>
        <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
          <GradientStop Color="#99182A20" Offset="0"/>
          <GradientStop Color="#CC182A20" Offset="1"/>
        </LinearGradientBrush>
      </Rectangle.Fill>
    </Rectangle>
    <Viewbox x:Name="Main" StretchDirection="DownOnly" Margin="40">
      <StackPanel Width="1000" HorizontalAlignment="Center" VerticalAlignment="Center">
        <TextBlock x:Name="Quote" FontSize="38" FontWeight="Bold" Foreground="White"
                   TextWrapping="Wrap" TextAlignment="Center">
          <TextBlock.Effect><DropShadowEffect BlurRadius="12" ShadowDepth="1" Opacity="0.6"/></TextBlock.Effect>
        </TextBlock>
        <Border x:Name="VideoBox" CornerRadius="14" Background="#55000000" Margin="0,28,0,0"
                Width="880" Height="495" Visibility="Collapsed">
          <MediaElement x:Name="Video" LoadedBehavior="Manual" UnloadedBehavior="Close" Stretch="Uniform"/>
        </Border>
        <TextBlock x:Name="Countdown" FontSize="96" FontWeight="Bold" Foreground="#CFE8C8"
                   TextAlignment="Center" FontFamily="Segoe UI" Margin="0,18,0,0">
          <TextBlock.Effect><DropShadowEffect BlurRadius="14" ShadowDepth="1" Opacity="0.5"/></TextBlock.Effect>
        </TextBlock>
        <TextBlock x:Name="Tip" FontSize="24" Foreground="#F1F5EE" TextWrapping="Wrap"
                   TextAlignment="Center" Margin="0,6,0,0"/>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,22,0,0">
          <Button x:Name="BtnMute" Style="{StaticResource BtnGlass}" Visibility="Collapsed"/>
          <Button x:Name="BtnEnd" Content="有急事提前结束" Style="{StaticResource BtnGlass}"/>
        </StackPanel>
        <TextBlock Text="休息结束后自动关闭"
                   FontSize="13" Foreground="#B5C4B8" TextAlignment="Center" Margin="0,10,0,0"/>
      </StackPanel>
    </Viewbox>
    <TextBlock x:Name="Side" Visibility="Collapsed" Text="休息中，看主屏幕哦"
               FontSize="32" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
  </Grid>
</Window>
'@

function Close-AllBreakWindows {
    $b = $script:B
    if (-not $b) { return }
    $b.AllowClose = $true
    if ($b.Timer) { $b.Timer.Stop() }
    if ($b.Video) { try { $b.Video.Stop(); $b.Video.Close() } catch { } }
    foreach ($x in @($b.Windows)) { if ($x -ne $b.Main) { try { $x.Close() } catch { } } }
    try { $b.Main.Close() } catch { }
}

function Update-MuteButton {
    $b = $script:B
    if ($b.Video.IsMuted) { $b.MuteBtn.Content = '打开声音（建议戴耳机）' }
    else                  { $b.MuteBtn.Content = '关闭声音' }
}

function Show-Break([int]$Seconds = 0) {
    $c = $script:C
    $tips = @($c.Tips)
    $totalSec = $Seconds
    if ($totalSec -le 0) {
        if ($script:TestMode) { $totalSec = 30 } else { $totalSec = [int]([double]$c.BreakMinutes * 60) }
    }
    if ($totalSec -lt 5) { $totalSec = 5 }
    $bg = New-BackgroundBrush (Get-RandomWallpaper)
    $videoPath = Get-RandomVideo
    $script:B = @{
        Left = $totalSec; AllowClose = $false; Windows = New-Object System.Collections.ArrayList
        Main = $null; Cd = $null; Tip = $null; Video = $null; MuteBtn = $null
        TipIdx = 0; Tick = 0; HasVideo = $false; Timer = $null; Tips = $tips
    }
    $screens = [System.Windows.Forms.Screen]::AllScreens
    $primary = [System.Windows.Forms.Screen]::PrimaryScreen
    $scale = 1.0
    try { $scale = $primary.Bounds.Width / [System.Windows.SystemParameters]::PrimaryScreenWidth } catch { }
    if ($scale -le 0) { $scale = 1.0 }
    $closing = {
        param($s, $e)
        if (-not $script:B.AllowClose) { $e.Cancel = $true }
    }
    foreach ($sc in $screens) {
        $w = New-XamlWindow $BreakXaml
        Protect-Window $w
        $w.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual
        $w.Left   = $sc.Bounds.Left / $scale
        $w.Top    = $sc.Bounds.Top / $scale
        $w.Width  = $sc.Bounds.Width / $scale
        $w.Height = $sc.Bounds.Height / $scale
        $w.FindName('Bg').Fill = $bg
        $w.Add_Loaded({ param($s, $e) $s.WindowState = [System.Windows.WindowState]::Maximized })
        $w.Add_Closing($closing)
        if ($sc.DeviceName -eq $primary.DeviceName -and -not $script:B.Main) {
            $script:B.Main = $w
            $script:B.Cd   = $w.FindName('Countdown')
            $script:B.Tip  = $w.FindName('Tip')
            $script:B.Video = $w.FindName('Video')
            $script:B.MuteBtn = $w.FindName('BtnMute')
            $w.FindName('Quote').Text = Get-RandomItem $c.Quotes
            $w.FindName('BtnEnd').Add_Click({ Close-AllBreakWindows })
            $script:B.Cd.Text = '{0:00}:{1:00}' -f [math]::Floor($totalSec / 60), ($totalSec % 60)
            if ($videoPath) {
                $script:B.HasVideo = $true
                $w.FindName('VideoBox').Visibility = 'Visible'
                $script:B.MuteBtn.Visibility = 'Visible'
                $script:B.Tip.Visibility = 'Collapsed'
                $v = $script:B.Video
                $v.IsMuted = [bool]$c.VideoMuted
                $v.Source = New-Object System.Uri($videoPath)
                $v.Add_MediaEnded({ param($s, $e) $s.Position = [TimeSpan]::Zero; $s.Play() })
                $v.Add_MediaFailed({
                    # 视频无法播放时，改为显示动作提示
                    $script:B.HasVideo = $false
                    $script:B.Main.FindName('VideoBox').Visibility = 'Collapsed'
                    $script:B.MuteBtn.Visibility = 'Collapsed'
                    $script:B.Tip.Text = $script:B.Tips[0]
                    $script:B.Tip.Visibility = 'Visible'
                })
                $script:B.MuteBtn.Add_Click({
                    $script:B.Video.IsMuted = -not $script:B.Video.IsMuted
                    Update-MuteButton
                })
                Update-MuteButton
                $w.Add_ContentRendered({ try { $script:B.Video.Play() } catch { } })
            } else {
                $script:B.Tip.Text = $tips[0]
            }
        } else {
            $w.FindName('Main').Visibility = 'Collapsed'
            $w.FindName('Side').Visibility = 'Visible'
        }
        [void]$script:B.Windows.Add($w)
    }
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromSeconds(1)
    $t.Add_Tick({
        $b = $script:B
        if ($b.AllowClose) { return }
        $b.Left = $b.Left - 1
        $b.Tick = $b.Tick + 1
        if ($b.Left -le 0) { Close-AllBreakWindows; return }
        $b.Cd.Text = '{0:00}:{1:00}' -f [math]::Floor($b.Left / 60), ($b.Left % 60)
        if (-not $b.HasVideo -and ($b.Tick % 20 -eq 0)) {
            $b.TipIdx = ($b.TipIdx + 1) % $b.Tips.Count
            $b.Tip.Text = $b.Tips[$b.TipIdx]
        }
        foreach ($x in @($b.Windows)) { $x.Topmost = $true }
        if (-not $b.Main.IsActive) { try { $b.Main.Activate() | Out-Null } catch { } }
    })
    $script:B.Timer = $t
    foreach ($x in @($script:B.Windows)) { if ($x -ne $script:B.Main) { $x.Show() } }
    $t.Start()
    [void]$script:B.Main.ShowDialog()
    Close-AllBreakWindows
    $script:B = $null
}

# =====================================================================
#  设置窗口
# =====================================================================
$SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Ctrl-Alt-Chill 设置" Width="920" Height="700"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" ShowInTaskbar="True" Topmost="True"
        WindowStartupLocation="CenterScreen" FontFamily="Microsoft YaHei UI"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <!--BTNSTYLES-->

    <Style x:Key="BtnLink" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="#5E8C6A"/>
      <Setter Property="Padding" Value="12,9"/>
    </Style>

    <Style x:Key="WinClose" TargetType="Button">
      <Setter Property="Width" Value="34"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Foreground" Value="#7F927F"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="17" Background="Transparent">
              <Path Data="M0,0 L10,10 M10,0 L0,10" Stroke="{TemplateBinding Foreground}" StrokeThickness="1.6"
                    HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#F6DCD6"/>
                <Setter Property="Foreground" Value="#B5533F"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="GroupName" Value="nav"/>
      <Setter Property="Foreground" Value="#4F6B57"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,0,6"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="Bd" CornerRadius="10" Background="Transparent" Padding="16,11">
              <Grid>
                <Border x:Name="Bar" Width="4" Height="16" CornerRadius="2" Background="#5E8C6A"
                        HorizontalAlignment="Left" Margin="-10,0,0,0" Visibility="Hidden"/>
                <ContentPresenter Margin="4,0,0,0" VerticalAlignment="Center"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#DCE8D7"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="White"/>
                <Setter TargetName="Bar" Property="Visibility" Value="Visible"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
                <Setter Property="Foreground" Value="#2F4F3A"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="White"/>
      <Setter Property="CornerRadius" Value="14"/>
      <Setter Property="Padding" Value="22,18"/>
      <Setter Property="Margin" Value="0,0,0,14"/>
      <Setter Property="BorderBrush" Value="#E2EBDE"/>
      <Setter Property="BorderThickness" Value="1"/>
    </Style>
    <Style x:Key="H" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#2F4F3A"/>
    </Style>
    <Style x:Key="RowT" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Foreground" Value="#2F4F3A"/>
    </Style>
    <Style x:Key="Desc" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Foreground" Value="#8A9A8C"/>
      <Setter Property="Margin" Value="0,3,0,0"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
    <Style x:Key="Unit" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Foreground" Value="#5A6B5D"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Margin" Value="10,0,0,0"/>
    </Style>

    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <ContentPresenter VerticalAlignment="Center" Margin="0,0,20,0"/>
              <Border x:Name="Track" Grid.Column="1" Width="46" Height="26" CornerRadius="13"
                      Background="#D5DED2" VerticalAlignment="Center">
                <Ellipse x:Name="Knob" Width="20" Height="20" Fill="White"
                         HorizontalAlignment="Left" Margin="3,0,0,0">
                  <Ellipse.Effect><DropShadowEffect BlurRadius="4" ShadowDepth="1" Opacity="0.2"/></Ellipse.Effect>
                </Ellipse>
              </Border>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Track" Property="Background" Value="#5E8C6A"/>
                <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
                <Setter TargetName="Knob" Property="Margin" Value="0,0,3,0"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Day" TargetType="ToggleButton">
      <Setter Property="Width" Value="42"/>
      <Setter Property="Height" Value="42"/>
      <Setter Property="Margin" Value="0,0,10,0"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Foreground" Value="#5A6B5D"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="Bd" CornerRadius="21" Background="#EEF3EB" BorderBrush="#DDE8D8" BorderThickness="1">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#5E8C6A"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#5E8C6A"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#5E8C6A"/>
                <Setter Property="Foreground" Value="White"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Step" TargetType="Button">
      <Setter Property="Width" Value="34"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" CornerRadius="17" Background="#EEF3EB" BorderBrush="#DDE8D8" BorderThickness="1">
              <Grid HorizontalAlignment="Center" VerticalAlignment="Center" Width="12" Height="12">
                <Rectangle Height="2" RadiusX="1" RadiusY="1" Fill="#2F4F3A" VerticalAlignment="Center"/>
                <Rectangle x:Name="V" Width="2" RadiusX="1" RadiusY="1" Fill="#2F4F3A" HorizontalAlignment="Center"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="Content" Value="minus">
                <Setter TargetName="V" Property="Visibility" Value="Collapsed"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#E1EBDC"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#5E8C6A"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#D6E7D0"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="StepVal" TargetType="TextBlock">
      <Setter Property="Width" Value="64"/>
      <Setter Property="FontSize" Value="17"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#2F4F3A"/>
      <Setter Property="TextAlignment" Value="Center"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>

    <Style x:Key="Combo" TargetType="ComboBox">
      <Setter Property="Width" Value="108"/>
      <Setter Property="Height" Value="36"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Foreground" Value="#2F4F3A"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton Focusable="False" ClickMode="Press"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border x:Name="B" CornerRadius="9" Background="#F7FAF5" BorderBrush="#D3E0CE" BorderThickness="1">
                      <Path HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"
                            Data="M0,0 L4.5,4.5 L9,0" Stroke="#5E8C6A" StrokeThickness="1.6"/>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True">
                        <Setter TargetName="B" Property="BorderBrush" Value="#5E8C6A"/>
                      </Trigger>
                      <Trigger Property="IsChecked" Value="True">
                        <Setter TargetName="B" Property="BorderBrush" Value="#5E8C6A"/>
                        <Setter TargetName="B" Property="Background" Value="White"/>
                      </Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter IsHitTestVisible="False" Margin="14,0,30,0" VerticalAlignment="Center"
                                Content="{TemplateBinding SelectionBoxItem}"/>
              <Popup IsOpen="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}}"
                     Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                <Border Background="White" CornerRadius="9" BorderBrush="#D3E0CE" BorderThickness="1"
                        Margin="0,4,6,6" MinWidth="{TemplateBinding ActualWidth}" MaxHeight="260">
                  <Border.Effect><DropShadowEffect BlurRadius="10" ShadowDepth="2" Opacity="0.15"/></Border.Effect>
                  <ScrollViewer Margin="4"><ItemsPresenter/></ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Setter Property="ItemContainerStyle">
        <Setter.Value>
          <Style TargetType="ComboBoxItem">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
              <Setter.Value>
                <ControlTemplate TargetType="ComboBoxItem">
                  <Border x:Name="B" CornerRadius="6" Background="Transparent" Padding="10,6">
                    <ContentPresenter/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsHighlighted" Value="True">
                      <Setter TargetName="B" Property="Background" Value="#EEF3EB"/>
                    </Trigger>
                    <Trigger Property="IsSelected" Value="True">
                      <Setter TargetName="B" Property="Background" Value="#D6E7D0"/>
                    </Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </Setter.Value>
            </Setter>
          </Style>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/>
      <Setter Property="MinWidth" Value="8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb">
                      <Border CornerRadius="4" Background="#C9D8C4"/>
                    </ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Area" TargetType="TextBox">
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Foreground" Value="#2F4F3A"/>
      <Setter Property="AcceptsReturn" Value="True"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="VerticalScrollBarVisibility" Value="Auto"/>
      <Setter Property="HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="Padding" Value="4"/>
    </Style>
  </Window.Resources>

  <Border Margin="16" CornerRadius="18" Background="#F4F8F1" BorderBrush="#D3E0CE" BorderThickness="1">
    <Border.Effect>
      <DropShadowEffect BlurRadius="24" ShadowDepth="2" Opacity="0.25"/>
    </Border.Effect>
    <Grid>
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="212"/>
        <ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>

      <!-- 左侧导航 -->
      <Border x:Name="Side" CornerRadius="18,0,0,18" Background="#E7F0E3">
        <DockPanel Margin="18,24,18,22">
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="4,0,0,30">
            <Border Width="42" Height="42" CornerRadius="21" Background="#4C996E">
              <TextBlock Text="歇" Foreground="White" FontSize="21" FontWeight="Bold"
                         HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,0,0,2"/>
            </Border>
            <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
              <TextBlock Text="Ctrl-Alt-Chill" FontSize="16" FontWeight="Bold" Foreground="#2F4F3A"/>
              <TextBlock x:Name="VerText" FontSize="12" Foreground="#7F927F" Margin="0,2,0,0"/>
            </StackPanel>
          </StackPanel>
          <TextBlock DockPanel.Dock="Bottom" Text="工作是老板的，&#x0a;身体是自己的。"
                     FontSize="12" Foreground="#8A9A8C" Margin="6,0,0,0" LineHeight="20"/>
          <StackPanel>
            <RadioButton x:Name="NavTime"  Tag="Time"  Content="提醒时间"   Style="{StaticResource Nav}" IsChecked="True"/>
            <RadioButton x:Name="NavBreak" Tag="Break" Content="休息方式"   Style="{StaticResource Nav}"/>
            <RadioButton x:Name="NavText"  Tag="Text"  Content="语录与动作" Style="{StaticResource Nav}"/>
            <RadioButton x:Name="NavMedia" Tag="Media" Content="壁纸与视频" Style="{StaticResource Nav}"/>
          </StackPanel>
        </DockPanel>
      </Border>

      <!-- 右侧内容 -->
      <Grid Grid.Column="1">
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <Grid x:Name="TitleBar" Background="Transparent" Margin="30,20,16,0">
          <StackPanel Margin="0,4,0,0">
            <TextBlock x:Name="PageTitle" FontSize="22" FontWeight="Bold" Foreground="#2F4F3A"/>
            <TextBlock x:Name="PageSub" FontSize="13" Foreground="#7F927F" Margin="0,5,0,0"/>
          </StackPanel>
          <Button x:Name="BtnClose" Style="{StaticResource WinClose}" HorizontalAlignment="Right" VerticalAlignment="Top"/>
        </Grid>

        <Grid Grid.Row="1" Margin="30,18,18,0">

          <!-- 页 1：提醒时间 -->
          <ScrollViewer x:Name="PageTime" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,12,4">
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="工作时间" Style="{StaticResource H}"/>
                  <Grid Margin="0,14,0,0">
                    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Text="上班 / 下班" Style="{StaticResource RowT}"/>
                      <TextBlock Text="只在这个时间段内提醒" Style="{StaticResource Desc}"/>
                    </StackPanel>
                    <StackPanel Grid.Column="1" Orientation="Horizontal">
                      <ComboBox x:Name="StartBox" Style="{StaticResource Combo}"/>
                      <TextBlock Text="至" Style="{StaticResource Unit}" Margin="12,0,12,0"/>
                      <ComboBox x:Name="EndBox" Style="{StaticResource Combo}"/>
                    </StackPanel>
                  </Grid>
                  <Grid Margin="0,16,0,0">
                    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Text="提醒间隔" Style="{StaticResource RowT}"/>
                      <TextBlock Text="每隔多久提醒一次起来活动" Style="{StaticResource Desc}"/>
                    </StackPanel>
                    <StackPanel Grid.Column="1" Orientation="Horizontal">
                      <Button x:Name="IvMinus" Tag="Iv:-1" Style="{StaticResource Step}" Content="minus"/>
                      <TextBlock x:Name="IvVal" Style="{StaticResource StepVal}"/>
                      <Button x:Name="IvPlus" Tag="Iv:1" Style="{StaticResource Step}" Content="plus"/>
                      <TextBlock Text="分钟" Style="{StaticResource Unit}" Width="40"/>
                    </StackPanel>
                  </Grid>
                </StackPanel>
              </Border>

              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <CheckBox x:Name="LunchOn" Style="{StaticResource Switch}">
                    <StackPanel>
                      <TextBlock Text="午休时间不提醒" Style="{StaticResource H}"/>
                      <TextBlock Text="午休时段内（含开始和结束时刻）的提醒会自动跳过" Style="{StaticResource Desc}"/>
                    </StackPanel>
                  </CheckBox>
                  <StackPanel x:Name="LunchRow" Orientation="Horizontal" Margin="0,14,0,0">
                    <ComboBox x:Name="LunchStartBox" Style="{StaticResource Combo}"/>
                    <TextBlock Text="至" Style="{StaticResource Unit}" Margin="12,0,12,0"/>
                    <ComboBox x:Name="LunchEndBox" Style="{StaticResource Combo}"/>
                  </StackPanel>
                </StackPanel>
              </Border>

              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="哪几天提醒" Style="{StaticResource H}"/>
                  <StackPanel Orientation="Horizontal" Margin="0,14,0,0">
                    <ToggleButton x:Name="Day1" Content="一" Style="{StaticResource Day}"/>
                    <ToggleButton x:Name="Day2" Content="二" Style="{StaticResource Day}"/>
                    <ToggleButton x:Name="Day3" Content="三" Style="{StaticResource Day}"/>
                    <ToggleButton x:Name="Day4" Content="四" Style="{StaticResource Day}"/>
                    <ToggleButton x:Name="Day5" Content="五" Style="{StaticResource Day}"/>
                    <ToggleButton x:Name="Day6" Content="六" Style="{StaticResource Day}"/>
                    <ToggleButton x:Name="Day0" Content="日" Style="{StaticResource Day}"/>
                  </StackPanel>
                </StackPanel>
              </Border>

              <Border Style="{StaticResource Card}" Background="#FBFDF9">
                <StackPanel>
                  <TextBlock Text="每天的提醒时间" Style="{StaticResource H}"/>
                  <TextBlock x:Name="PreviewSum" Style="{StaticResource Desc}" Margin="0,4,0,12"/>
                  <WrapPanel x:Name="PreviewPanel"/>
                </StackPanel>
              </Border>
            </StackPanel>
          </ScrollViewer>

          <!-- 页 2：休息方式 -->
          <ScrollViewer x:Name="PageBreak" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="0,0,12,4">
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Text="每次休息" Style="{StaticResource H}"/>
                      <TextBlock Text="有人 5 分钟刚好，有人 3 分钟就够，按自己习惯来" Style="{StaticResource Desc}"/>
                    </StackPanel>
                    <StackPanel Grid.Column="1" Orientation="Horizontal">
                      <Button x:Name="BreakMinus" Tag="Break:-1" Style="{StaticResource Step}" Content="minus"/>
                      <TextBlock x:Name="BreakVal" Style="{StaticResource StepVal}"/>
                      <Button x:Name="BreakPlus" Tag="Break:1" Style="{StaticResource Step}" Content="plus"/>
                      <TextBlock Text="分钟" Style="{StaticResource Unit}" Width="40"/>
                    </StackPanel>
                  </Grid>
                  <Grid Margin="0,18,0,0">
                    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Text="提醒弹窗倒计时" Style="{StaticResource H}"/>
                      <TextBlock Text="这么多秒内没操作，就自动开始休息" Style="{StaticResource Desc}"/>
                    </StackPanel>
                    <StackPanel Grid.Column="1" Orientation="Horizontal">
                      <Button x:Name="WarnMinus" Tag="Warn:-1" Style="{StaticResource Step}" Content="minus"/>
                      <TextBlock x:Name="WarnVal" Style="{StaticResource StepVal}"/>
                      <Button x:Name="WarnPlus" Tag="Warn:1" Style="{StaticResource Step}" Content="plus"/>
                      <TextBlock Text="秒" Style="{StaticResource Unit}" Width="40"/>
                    </StackPanel>
                  </Grid>
                  <Grid Margin="0,18,0,0">
                    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <StackPanel VerticalAlignment="Center">
                      <TextBlock Text="人不在就不打扰" Style="{StaticResource H}"/>
                      <TextBlock Text="到点时已经离开电脑这么久（去开会/吃饭了），就跳过本次" Style="{StaticResource Desc}"/>
                    </StackPanel>
                    <StackPanel Grid.Column="1" Orientation="Horizontal">
                      <Button x:Name="IdleMinus" Tag="Idle:-1" Style="{StaticResource Step}" Content="minus"/>
                      <TextBlock x:Name="IdleVal" Style="{StaticResource StepVal}"/>
                      <Button x:Name="IdlePlus" Tag="Idle:1" Style="{StaticResource Step}" Content="plus"/>
                      <TextBlock Text="分钟" Style="{StaticResource Unit}" Width="40"/>
                    </StackPanel>
                  </Grid>
                </StackPanel>
              </Border>

              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <CheckBox x:Name="HideShare" Style="{StaticResource Switch}">
                    <StackPanel>
                      <TextBlock Text="共享屏幕时对别人隐藏" Style="{StaticResource H}"/>
                      <TextBlock x:Name="HideShareDesc" Text="开会共享屏幕或录屏时，别人看不到提醒和休息界面（需要 Windows 10 2004 或更新版本）" Style="{StaticResource Desc}"/>
                    </StackPanel>
                  </CheckBox>
                  <Border Height="1" Background="#EDF2EA" Margin="0,16,0,16"/>
                  <CheckBox x:Name="AutoStart" Style="{StaticResource Switch}">
                    <StackPanel>
                      <TextBlock Text="开机自动启动" Style="{StaticResource H}"/>
                      <TextBlock Text="如果公司电脑限制了开机启动，也可以每天手动双击 Start-CtrlAltChill.vbs" Style="{StaticResource Desc}"/>
                    </StackPanel>
                  </CheckBox>
                </StackPanel>
              </Border>
            </StackPanel>
          </ScrollViewer>

          <!-- 页 3：语录与动作 -->
          <Grid x:Name="PageText" Visibility="Collapsed" Margin="0,0,12,4">
            <Grid.RowDefinitions><RowDefinition Height="3*"/><RowDefinition Height="2*"/></Grid.RowDefinitions>
            <Border Style="{StaticResource Card}">
              <DockPanel>
                <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
                  <Button x:Name="BtnQuoteDefault" DockPanel.Dock="Right" Content="恢复默认" Style="{StaticResource BtnLink}" Margin="0" Padding="8,4"/>
                  <StackPanel>
                    <TextBlock Text="搞笑语录" Style="{StaticResource H}"/>
                    <TextBlock Text="每行一句，每次提醒随机抽一句" Style="{StaticResource Desc}"/>
                  </StackPanel>
                </DockPanel>
                <Border CornerRadius="10" Background="#F7FAF5" BorderBrush="#DDE8D8" BorderThickness="1" Padding="8,6">
                  <TextBox x:Name="QuotesBox" Style="{StaticResource Area}"/>
                </Border>
              </DockPanel>
            </Border>
            <Border Grid.Row="1" Style="{StaticResource Card}" Margin="0">
              <DockPanel>
                <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
                  <Button x:Name="BtnTipDefault" DockPanel.Dock="Right" Content="恢复默认" Style="{StaticResource BtnLink}" Margin="0" Padding="8,4"/>
                  <StackPanel>
                    <TextBlock Text="放松动作" Style="{StaticResource H}"/>
                    <TextBlock Text="没有视频时显示，每 20 秒换一个" Style="{StaticResource Desc}"/>
                  </StackPanel>
                </DockPanel>
                <Border CornerRadius="10" Background="#F7FAF5" BorderBrush="#DDE8D8" BorderThickness="1" Padding="8,6">
                  <TextBox x:Name="TipsBox" Style="{StaticResource Area}"/>
                </Border>
              </DockPanel>
            </Border>
          </Grid>

          <!-- 页 4：壁纸与视频 -->
          <ScrollViewer x:Name="PageMedia" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="0,0,12,4">
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="随机壁纸" Style="{StaticResource H}"/>
                  <TextBlock x:Name="WallInfo" Style="{StaticResource Desc}"/>
                  <Button x:Name="BtnOpenWall" Content="打开 wallpapers 文件夹" Style="{StaticResource Btn}"
                          HorizontalAlignment="Left" Margin="0,14,0,16"/>
                  <CheckBox x:Name="WinWall" Style="{StaticResource Switch}">
                    <StackPanel>
                      <TextBlock Text="文件夹为空时，使用 Windows 自带壁纸" Style="{StaticResource RowT}"/>
                      <TextBlock Text="关闭后用护眼绿色渐变背景" Style="{StaticResource Desc}"/>
                    </StackPanel>
                  </CheckBox>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="跟练视频" Style="{StaticResource H}"/>
                  <TextBlock x:Name="VideoInfo" Style="{StaticResource Desc}"/>
                  <Button x:Name="BtnOpenVideo" Content="打开 videos 文件夹" Style="{StaticResource Btn}"
                          HorizontalAlignment="Left" Margin="0,14,0,16"/>
                  <CheckBox x:Name="Muted" Style="{StaticResource Switch}">
                    <StackPanel>
                      <TextBlock Text="视频默认静音" Style="{StaticResource RowT}"/>
                      <TextBlock Text="休息界面里可以随时打开声音（建议戴耳机）" Style="{StaticResource Desc}"/>
                    </StackPanel>
                  </CheckBox>
                </StackPanel>
              </Border>
            </StackPanel>
          </ScrollViewer>
        </Grid>

        <!-- 底部按钮 -->
        <Border Grid.Row="2" BorderBrush="#DDE8D8" BorderThickness="0,1,0,0" Margin="30,12,30,0" Padding="0,16,0,20">
          <DockPanel LastChildFill="True">
            <Button x:Name="BtnPreview" DockPanel.Dock="Left" Content="预览休息界面" Style="{StaticResource Btn}" Margin="0"/>
            <Button x:Name="BtnSave" DockPanel.Dock="Right" Content="保存" Style="{StaticResource BtnPrimary}" Margin="10,0,0,0" MinWidth="100"/>
            <Button x:Name="BtnCancel" DockPanel.Dock="Right" Content="取消" Style="{StaticResource Btn}" Margin="10,0,0,0"/>
            <Button x:Name="BtnDefault" DockPanel.Dock="Right" Content="恢复全部默认" Style="{StaticResource BtnLink}" Margin="0"/>
            <TextBlock x:Name="ErrText" Foreground="#B5533F" FontSize="13" VerticalAlignment="Center"
                       TextWrapping="Wrap" Margin="14,0,8,0"/>
          </DockPanel>
        </Border>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

$script:PageInfo = @{
    Time  = @('提醒时间', '什么时候提醒你起来动一动')
    Break = @('休息方式', '休息多久、怎么提醒，都由你决定')
    Text  = @('语录与动作', '换成你和同事都爱看的段子')
    Media = @('壁纸与视频', '放进文件夹的图片和视频会被随机使用')
}

function Get-SC([string]$name) { return $script:S.Win.FindName($name) }

function Get-TimeOptions {
    for ($m = 6 * 60; $m -lt 24 * 60; $m += 15) { '{0:00}:{1:00}' -f [math]::Floor($m / 60), ($m % 60) }
}

function Set-ComboTime($cb, [string]$val) {
    $cb.Items.Clear()
    $opts = @(Get-TimeOptions)
    if ($opts -notcontains $val) { $opts = @($opts + $val | Sort-Object) }
    foreach ($o in $opts) { [void]$cb.Items.Add($o) }
    $cb.SelectedItem = $val
}

function Update-StepText([string]$k) {
    $st = $script:S.Step[$k]
    $txt = Get-SC ($k + 'Val')
    if ($st.Val -eq 0 -and $st.Zero) { $txt.Text = $st.Zero } else { $txt.Text = [string]$st.Val }
}

function Set-SettingsForm($c, [bool]$autoOn) {
    $script:S.Ready = $false
    Set-ComboTime (Get-SC 'StartBox') $c.WorkStart
    Set-ComboTime (Get-SC 'EndBox') $c.WorkEnd
    Set-ComboTime (Get-SC 'LunchStartBox') $c.LunchStart
    Set-ComboTime (Get-SC 'LunchEndBox') $c.LunchEnd
    (Get-SC 'LunchOn').IsChecked = [bool]$c.LunchEnabled
    for ($i = 0; $i -le 6; $i++) { (Get-SC ('Day' + $i)).IsChecked = (@($c.WorkDays) -contains $i) }
    $script:S.Step.Iv.Val    = [int]$c.IntervalMinutes
    $script:S.Step.Break.Val = [int][Math]::Max(1, [Math]::Round([double]$c.BreakMinutes))
    $script:S.Step.Warn.Val  = [int]$c.WarnSeconds
    $script:S.Step.Idle.Val  = [int]$c.IdleSkipMinutes
    foreach ($k in @($script:S.Step.Keys)) { Update-StepText $k }
    (Get-SC 'HideShare').IsChecked = ([bool]$c.HideWhenSharing -and $script:NativeOk)
    (Get-SC 'AutoStart').IsChecked = $autoOn
    (Get-SC 'WinWall').IsChecked   = [bool]$c.UseWindowsWallpapers
    (Get-SC 'Muted').IsChecked     = [bool]$c.VideoMuted
    (Get-SC 'QuotesBox').Text = (@($c.Quotes) -join "`r`n")
    (Get-SC 'TipsBox').Text   = (@($c.Tips) -join "`r`n")
    $script:S.Ready = $true
    Update-SettingsPreview
}

function Read-SettingsForm {
    $n = Copy-Config $script:C
    $n.WorkStart       = [string](Get-SC 'StartBox').SelectedItem
    $n.WorkEnd         = [string](Get-SC 'EndBox').SelectedItem
    $n.LunchEnabled    = [bool](Get-SC 'LunchOn').IsChecked
    $n.LunchStart      = [string](Get-SC 'LunchStartBox').SelectedItem
    $n.LunchEnd        = [string](Get-SC 'LunchEndBox').SelectedItem
    $n.WorkDays        = @(0..6 | Where-Object { [bool](Get-SC ('Day' + $_)).IsChecked })
    $n.IntervalMinutes = $script:S.Step.Iv.Val
    $n.BreakMinutes    = $script:S.Step.Break.Val
    $n.WarnSeconds     = $script:S.Step.Warn.Val
    $n.IdleSkipMinutes = $script:S.Step.Idle.Val
    $n.HideWhenSharing = [bool](Get-SC 'HideShare').IsChecked
    $n.UseWindowsWallpapers = [bool](Get-SC 'WinWall').IsChecked
    $n.VideoMuted      = [bool](Get-SC 'Muted').IsChecked
    $q = @((Get-SC 'QuotesBox').Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($q.Count -eq 0) { $q = $script:DefaultQuotes }
    $t = @((Get-SC 'TipsBox').Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($t.Count -eq 0) { $t = $script:DefaultTips }
    $n.Quotes = $q
    $n.Tips   = $t
    return $n
}

function Test-SettingsDraft($n) {
    if ((ConvertTo-TOD $n.WorkEnd) -le (ConvertTo-TOD $n.WorkStart)) { return '下班时间要晚于上班时间哦' }
    if ($n.LunchEnabled -and (ConvertTo-TOD $n.LunchEnd) -le (ConvertTo-TOD $n.LunchStart)) { return '午休结束时间要晚于开始时间哦' }
    if (@($n.WorkDays).Count -eq 0) { return '至少选一天提醒吧' }
    if (@(Get-ReminderTimes $n).Count -eq 0) { return '这个设置下一次提醒都没有，调一下时间或间隔？' }
    return $null
}

function Update-SettingsPreview {
    if (-not $script:S -or -not $script:S.Ready) { return }
    $n = Read-SettingsForm
    $lunchOn = [bool]$n.LunchEnabled
    (Get-SC 'LunchRow').IsEnabled = $lunchOn
    if ($lunchOn) { (Get-SC 'LunchRow').Opacity = 1 } else { (Get-SC 'LunchRow').Opacity = 0.4 }
    $panel = Get-SC 'PreviewPanel'
    $panel.Children.Clear()
    $times = @()
    if ((ConvertTo-TOD $n.WorkEnd) -gt (ConvertTo-TOD $n.WorkStart)) { $times = @(Get-ReminderTimes $n) }
    foreach ($t in $times) {
        $chip = New-Object System.Windows.Controls.Border
        $chip.CornerRadius = New-Object System.Windows.CornerRadius(15)
        $chip.Background = $script:S.ChipBrush
        $chip.Padding = New-Object System.Windows.Thickness(14, 5, 14, 6)
        $chip.Margin = New-Object System.Windows.Thickness(0, 0, 8, 8)
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = $t.ToString('hh\:mm')
        $tb.FontSize = 14
        $tb.FontWeight = [System.Windows.FontWeights]::SemiBold
        $tb.Foreground = $script:S.ChipFg
        $chip.Child = $tb
        [void]$panel.Children.Add($chip)
    }
    $names = @('日', '一', '二', '三', '四', '五', '六')
    $days = @(@(1, 2, 3, 4, 5, 6, 0) | Where-Object { @($n.WorkDays) -contains $_ } | ForEach-Object { $names[$_] })
    $sum = (Get-SC 'PreviewSum')
    if ($times.Count -eq 0) { $sum.Text = '这个设置下没有提醒，检查一下上下班时间或间隔' }
    elseif ($days.Count -eq 0) { $sum.Text = '还没选哪几天提醒' }
    else { $sum.Text = "每周" + ($days -join '、') + "，每天 $($times.Count) 次，每次休息 $($n.BreakMinutes) 分钟" }
    (Get-SC 'ErrText').Text = ''
}

function Update-MediaInfo {
    $wc = (Get-MediaFiles $script:WallDir $script:ImgExts).Count
    $vc = (Get-MediaFiles $script:VideoDir $script:VidExts).Count
    if ($wc -gt 0) { (Get-SC 'WallInfo').Text = "已放入 $wc 张图片（jpg / png / bmp），每次休息随机选一张" }
    else { (Get-SC 'WallInfo').Text = '还没有放图片。把喜欢的 jpg / png 放进 wallpapers 文件夹即可' }
    if ($vc -gt 0) { (Get-SC 'VideoInfo').Text = "已放入 $vc 个视频（mp4 / wmv / avi），休息时随机播放一个跟着练" }
    else { (Get-SC 'VideoInfo').Text = '还没有放视频。放进 videos 文件夹后，休息时会自动播放；没有视频就显示放松动作' }
}

function Show-SettingsPage([string]$key) {
    foreach ($k in @('Time', 'Break', 'Text', 'Media')) {
        if ($k -eq $key) { (Get-SC ('Page' + $k)).Visibility = 'Visible' } else { (Get-SC ('Page' + $k)).Visibility = 'Collapsed' }
    }
    (Get-SC 'PageTitle').Text = $script:PageInfo[$key][0]
    (Get-SC 'PageSub').Text   = $script:PageInfo[$key][1]
    if ($key -eq 'Media') { Update-MediaInfo }
}

function Show-Settings {
    if ($script:Busy) { return }
    $script:Busy = $true
    try { Show-SettingsCore }
    catch {
        Write-Log ('设置窗口出错: ' + $_.Exception.Message)
        [System.Windows.Forms.MessageBox]::Show("设置窗口打开失败：`n" + $_.Exception.Message, 'Ctrl-Alt-Chill') | Out-Null
    }
    finally { $script:Busy = $false; $script:S = $null }
    Update-Tray
}

function Show-SettingsCore {
    $w = New-XamlWindow $SettingsXaml
    Protect-Window $w
    $script:S = @{
        Win = $w; Ready = $false
        ChipBrush = (New-Brush '#E1EBDC'); ChipFg = (New-Brush '#2F4F3A')
        Step = @{
            Iv    = @{ Min = 15; Max = 240; Step = 5; Val = 60; Zero = $null }
            Break = @{ Min = 1;  Max = 30;  Step = 1;  Val = 5;  Zero = $null }
            Warn  = @{ Min = 0;  Max = 300; Step = 15; Val = 60; Zero = '不自动' }
            Idle  = @{ Min = 0;  Max = 60;  Step = 5;  Val = 5;  Zero = '关闭' }
        }
    }
    (Get-SC 'VerText').Text = "设置 · $($script:Version)"
    if (-not $script:NativeOk) {
        (Get-SC 'HideShare').IsEnabled = $false
        (Get-SC 'HideShareDesc').Text = '当前电脑的安全策略不支持这个功能'
    }

    # 加减按钮
    $stepClick = {
        param($s, $e)
        $parts = ([string]$s.Tag).Split(':')
        $st = $script:S.Step[$parts[0]]
        $v = [int]$st.Val + [int]$parts[1] * [int]$st.Step
        if ($v -lt $st.Min) { $v = $st.Min }
        if ($v -gt $st.Max) { $v = $st.Max }
        $st.Val = $v
        Update-StepText $parts[0]
        Update-SettingsPreview
    }
    foreach ($k in @('Iv', 'Break', 'Warn', 'Idle')) {
        foreach ($sfx in @('Minus', 'Plus')) {
            $b = Get-SC ($k + $sfx)
            $b.Add_Click($stepClick)
        }
    }

    $refresh = { Update-SettingsPreview }
    foreach ($n in @('StartBox', 'EndBox', 'LunchStartBox', 'LunchEndBox')) { (Get-SC $n).Add_SelectionChanged($refresh) }
    (Get-SC 'LunchOn').Add_Checked($refresh)
    (Get-SC 'LunchOn').Add_Unchecked($refresh)
    for ($i = 0; $i -le 6; $i++) {
        (Get-SC ('Day' + $i)).Add_Checked($refresh)
        (Get-SC ('Day' + $i)).Add_Unchecked($refresh)
    }

    # 导航
    $nav = { param($s, $e) Show-SettingsPage ([string]$s.Tag) }
    foreach ($n in @('NavTime', 'NavBreak', 'NavText', 'NavMedia')) { (Get-SC $n).Add_Checked($nav) }

    # 拖动窗口
    $drag = { param($s, $e) try { $script:S.Win.DragMove() } catch { } }
    (Get-SC 'TitleBar').Add_MouseLeftButtonDown($drag)
    (Get-SC 'Side').Add_MouseLeftButtonDown($drag)

    (Get-SC 'BtnClose').Add_Click({ $script:S.Win.Close() })
    (Get-SC 'BtnCancel').Add_Click({ $script:S.Win.Close() })
    (Get-SC 'BtnOpenWall').Add_Click({ Start-Process explorer.exe ('"' + $script:WallDir + '"') })
    (Get-SC 'BtnOpenVideo').Add_Click({ Start-Process explorer.exe ('"' + $script:VideoDir + '"') })
    (Get-SC 'BtnQuoteDefault').Add_Click({ (Get-SC 'QuotesBox').Text = ($script:DefaultQuotes -join "`r`n") })
    (Get-SC 'BtnTipDefault').Add_Click({ (Get-SC 'TipsBox').Text = ($script:DefaultTips -join "`r`n") })
    (Get-SC 'BtnDefault').Add_Click({
        Set-SettingsForm (New-DefaultConfig) $false
        (Get-SC 'ErrText').Text = '已恢复默认，点「保存」后生效'
    })
    (Get-SC 'BtnPreview').Add_Click({
        $old = $script:C
        $script:C = Read-SettingsForm
        try { Show-Break 15 } finally { $script:C = $old }
        Update-MediaInfo
    })
    (Get-SC 'BtnSave').Add_Click({
        $n = Read-SettingsForm
        $err = Test-SettingsDraft $n
        if ($err) { (Get-SC 'ErrText').Text = $err; return }
        $want = [bool](Get-SC 'AutoStart').IsChecked
        $script:C = $n
        [void](Save-Config $n)
        $autoOk = $true
        if ($want -or (Test-Path $script:StartupLnk)) { $autoOk = Set-Autostart $want }
        $script:SnoozeCount = 0
        $script:NextDue = Get-NextDue (Get-Date)
        $script:S.Win.Close()
        if (-not $autoOk) {
            $script:Tray.ShowBalloonTip(5000, '设置已保存', '但开机自动启动没设置成功（可能是公司策略限制），可以每天手动启动。', [System.Windows.Forms.ToolTipIcon]::Info)
        } else {
            $script:Tray.ShowBalloonTip(3000, '设置已保存', "下次提醒：$(Format-Due $script:NextDue)", [System.Windows.Forms.ToolTipIcon]::Info)
        }
    })
    $w.Add_KeyDown({ param($s, $e) if ($e.Key -eq [System.Windows.Input.Key]::Escape) { $script:S.Win.Close() } })

    Set-SettingsForm $script:C (Test-Path $script:StartupLnk)
    Show-SettingsPage 'Time'
    $w.Add_ContentRendered({ param($s, $e) $s.Activate() | Out-Null; $s.Topmost = $false })
    [void]$w.ShowDialog()
}

# =====================================================================
#  托盘图标与主调度
# =====================================================================
$script:C = Load-Config
if (-not (Test-Path $script:ConfigPath)) { [void](Save-Config $script:C) }
$script:SnoozeCount = 0
$script:Busy = $false
$script:S = $null
if ($script:TestMode) { $script:NextDue = (Get-Date).AddSeconds(5) }
else                  { $script:NextDue = Get-NextDue (Get-Date) }

$script:Tray = New-Object System.Windows.Forms.NotifyIcon
$script:Tray.Icon = $script:AppIcon
$script:Tray.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menu.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$script:MiNext = New-Object System.Windows.Forms.ToolStripMenuItem('下次提醒：--')
$script:MiNext.Enabled = $false
$miNow    = New-Object System.Windows.Forms.ToolStripMenuItem('现在就休息')
$miPause  = New-Object System.Windows.Forms.ToolStripMenuItem('暂停提醒 1 小时')
$miSet    = New-Object System.Windows.Forms.ToolStripMenuItem('设置…')
$miFolder = New-Object System.Windows.Forms.ToolStripMenuItem('打开程序文件夹')
$miExit   = New-Object System.Windows.Forms.ToolStripMenuItem('退出')
$miSet.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9, [System.Drawing.FontStyle]::Bold)
[void]$menu.Items.Add($script:MiNext)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miNow)
[void]$menu.Items.Add($miPause)
[void]$menu.Items.Add($miSet)
[void]$menu.Items.Add($miFolder)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miExit)
$script:Tray.ContextMenuStrip = $menu

function Update-Tray {
    $txt = Format-Due $script:NextDue
    $script:MiNext.Text = "下次提醒：$txt"
    $script:Tray.Text = "Ctrl-Alt-Chill - 下次 $txt"
}

function Stop-App {
    $script:MainTimer.Stop()
    $script:Tray.Visible = $false
    $script:Tray.Dispose()
    [System.Windows.Forms.Application]::Exit()
}

function Invoke-Break {
    Show-Break
    $script:SnoozeCount = 0
    $script:NextDue = Get-NextDue ((Get-Date).AddMinutes(30))
    Update-Tray
    if ($script:TestMode) {
        [System.Windows.Forms.MessageBox]::Show('测试完成！正式使用请双击 Start-CtrlAltChill.vbs。', 'Ctrl-Alt-Chill') | Out-Null
        Stop-App
        return
    }
    $script:Tray.ShowBalloonTip(4000, '休息完成', "做得好！下次提醒：$(Format-Due $script:NextDue)", [System.Windows.Forms.ToolTipIcon]::Info)
}

$miNow.Add_Click({
    if ($script:Busy) { return }
    $script:Busy = $true
    try { Invoke-Break } catch { Write-Log ('休息界面出错: ' + $_.Exception.Message) } finally { $script:Busy = $false }
})
$miPause.Add_Click({
    $script:SnoozeCount = 0
    $script:NextDue = (Get-Date).AddHours(1)
    Update-Tray
    $script:Tray.ShowBalloonTip(3000, '已暂停', "下次提醒：$(Format-Due $script:NextDue)", [System.Windows.Forms.ToolTipIcon]::Info)
})
$miSet.Add_Click({ Show-Settings })
$miFolder.Add_Click({ Start-Process explorer.exe ('"' + $AppDir + '"') })
$miExit.Add_Click({ Stop-App })
$script:Tray.Add_MouseDoubleClick({ Show-Settings })

$script:MainTimer = New-Object System.Windows.Forms.Timer
if ($script:TestMode) { $script:MainTimer.Interval = 1000 } else { $script:MainTimer.Interval = 10000 }
$script:MainTimer.Add_Tick({
    if ($script:Busy) { return }
    $now = Get-Date
    if ($now -lt $script:NextDue) { return }
    if (-not $script:TestMode) {
        $lateMin = ($now - $script:NextDue).TotalMinutes
        if ((-not (Test-WorkTime $now)) -or $lateMin -gt 15) {
            $script:SnoozeCount = 0
            $script:NextDue = Get-NextDue $now
            Update-Tray
            return
        }
        $idleMin = [int]$script:C.IdleSkipMinutes
        if ($idleMin -gt 0 -and (Get-IdleSeconds) -ge ($idleMin * 60)) {
            $script:SnoozeCount = 0
            $script:NextDue = Get-NextDue ($now.AddMinutes(30))
            Update-Tray
            return
        }
    }
    $script:Busy = $true
    try {
        $r = Show-Warning
        if ($r -eq 'skip') {
            $script:SnoozeCount = 0
            $script:NextDue = Get-NextDue (Get-Date)
            Update-Tray
            $script:Tray.ShowBalloonTip(3000, '已跳过本次', "下次提醒：$(Format-Due $script:NextDue)", [System.Windows.Forms.ToolTipIcon]::Info)
        }
        elseif ($r -like 'snooze:*') {
            $m = [int]($r.Split(':')[1])
            $script:SnoozeCount++
            if ($script:TestMode) { $script:NextDue = (Get-Date).AddSeconds(10) }
            else                  { $script:NextDue = (Get-Date).AddMinutes($m) }
            Update-Tray
        } else {
            Invoke-Break
        }
    } catch {
        Write-Log ('提醒出错: ' + $_.Exception.Message)
        $script:NextDue = Get-NextDue (Get-Date)
    } finally {
        $script:Busy = $false
    }
})

Update-Tray
if ($script:TestMode) { $startMsg = '测试模式：5 秒后弹出提醒（休息 30 秒）' }
else                  { $startMsg = "已启动，下次提醒：$(Format-Due $script:NextDue)。双击「歇」字图标打开设置" }
$script:Tray.ShowBalloonTip(4000, 'Ctrl-Alt-Chill', $startMsg, [System.Windows.Forms.ToolTipIcon]::Info)
$script:MainTimer.Start()
[System.Windows.Forms.Application]::Run()
try { $script:Mutex.ReleaseMutex() } catch { }
