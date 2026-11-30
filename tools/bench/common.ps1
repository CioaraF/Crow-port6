# Shared by the bench scripts (dot-sourced): where things are, and the window helpers.
#
# Paths come from, in order: the script's own parameters, the environment, then
# crow-victory.local.cmd at the repository root (the same file Play-Crow-Victory.cmd reads):
#   CROW_GAME_EXE   the title's executable (your own dump)                     required
#   CROW_DATA_ROOT  settings, logs, cache, saves, bench results (outside git)  default: ..\crow-victory-data
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

function Read-LocalPaths {
    $local = Join-Path $Repo 'crow-victory.local.cmd'
    if (-not (Test-Path $local)) { return }
    foreach ($line in Get-Content $local) {
        if ($line -match '^\s*set\s+"?(CROW_[A-Z_]+)=([^"]*)"?\s*$') {
            if (-not [Environment]::GetEnvironmentVariable($Matches[1])) {
                [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2].Replace('%~dp0', "$Repo\"))
            }
        }
    }
}
Read-LocalPaths

$GameExe = $env:CROW_GAME_EXE
if (-not $GameExe -or -not (Test-Path $GameExe)) {
    throw "Set CROW_GAME_EXE to the title's executable (environment or crow-victory.local.cmd); now: '$GameExe'"
}
$DataRoot = if ($env:CROW_DATA_ROOT) { $env:CROW_DATA_ROOT } else { [IO.Path]::GetFullPath((Join-Path $Repo '..\crow-victory-data')) }
$Exe = if ($env:CROW_BENCH_BUILD) { $env:CROW_BENCH_BUILD } else { Join-Path $Repo 'target\release\crow-victory.exe' }
$ProcName = [IO.Path]::GetFileNameWithoutExtension($Exe)
$TestHome = Join-Path $DataRoot 'testhome'          # the tests' own settings and logs
$Pristine = Join-Path $DataRoot 'saves-pristine'    # one folder per save snapshot: a copy of a data folder
$Out = Join-Path $DataRoot 'bench-results'          # CSV, log and screenshots of every run
foreach ($d in $TestHome, $Out) { New-Item -ItemType Directory -Force $d | Out-Null }

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
if (-not ('CrowWin' -as [type])) {
    Add-Type @'
using System; using System.Runtime.InteropServices;
public static class CrowWin {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  public static void Press(byte vk) { keybd_event(vk, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(150); keybd_event(vk, 0, 2, UIntPtr.Zero); System.Threading.Thread.Sleep(250); }
}
'@
}

# The game's window: the process with the largest working set of that name (the launcher's
# warm-up child, when there is one, is the smaller).
function Get-Game { Get-Process $ProcName -ErrorAction SilentlyContinue | Sort-Object WorkingSet64 -Descending | Select-Object -First 1 }
function Show-Game($p) { [CrowWin]::ShowWindow($p.MainWindowHandle, 9) | Out-Null; [CrowWin]::SetForegroundWindow($p.MainWindowHandle) | Out-Null; Start-Sleep -Milliseconds 400 }

# The whole screen, or with -Window only the game's window at half size.
function Save-Shot([string]$path, [switch]$Window) {
    if ($Window) {
        $p = Get-Game; if (-not $p) { return }
        $r = New-Object CrowWin+RECT; [CrowWin]::GetWindowRect($p.MainWindowHandle, [ref]$r) | Out-Null
        $x = $r.L; $y = $r.T; $w = $r.R - $r.L; $h = $r.B - $r.T
    } else {
        $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
        $x = $b.Left; $y = $b.Top; $w = $b.Width; $h = $b.Height
    }
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($x, $y, 0, 0, $bmp.Size)
    if ($Window) { $small = New-Object System.Drawing.Bitmap $bmp, ([int]($w / 2)), ([int]($h / 2)); $small.Save($path, [System.Drawing.Imaging.ImageFormat]::Png); $small.Dispose() }
    else { $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png) }
    $g.Dispose(); $bmp.Dispose()
}

# Starts the build on a fresh copy of a save snapshot with the test home; returns the start time.
# Series S, no warm-up restart; $LauncherArgs (e.g. '--set VICTORY_X=1') go to `play`.
function Start-Bench([string]$Tag, [string]$Save, [string]$LauncherArgs) {
    foreach ($n in @($ProcName, 'victory')) {
        for ($i = 0; $i -lt 30 -and (Get-Process $n -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Seconds 1 }
        if (Get-Process $n -ErrorAction SilentlyContinue) { throw "$n is already running; not starting another" }
    }
    if (-not (Test-Path (Join-Path $Pristine $Save))) { throw "no save snapshot '$Save' in $Pristine (see tools\bench\README.md)" }
    $data = Join-Path $DataRoot "testdata-$Tag"
    if (Test-Path $data) { Remove-Item -Recurse -Force $data }
    Copy-Item -Recurse (Join-Path $Pristine $Save) $data
    $env:VICTORY_HOME = $TestHome
    $env:VICTORY_CACHE_DIR = Join-Path $DataRoot 'cache'
    $env:VICTORY_DATA_DIR = $data
    $env:VICTORY_GAME_DIR = Split-Path -Parent $GameExe
    $config = Join-Path $Repo 'victory.toml'
    if (Test-Path $config) { $env:VICTORY_CONFIG = $config }
    $env:CROW_BENCH_EXE = $Exe
    $env:CROW_BENCH_GAME = $GameExe
    $bench = Join-Path $PSScriptRoot 'bench.cmd'
    $started = Get-Date
    Start-Process cmd.exe -ArgumentList "/c `"`"$bench`" $LauncherArgs`"" -WindowStyle Minimized | Out-Null
    $started
}

# Writes the test home's settings (what the F1 menu would save): Series S, DLSS off, the FSR
# scale given, frame generation off unless asked, no frame cap, the frame-rate line in the log.
function Set-BenchSettings([string]$Fsr = 'quality-amd', [int]$FrameGen = 0, [string[]]$Extra = @()) {
    $lines = @('VICTORY_MENU_CONSOLE=series-s', 'VICTORY_MENU_DLSS=off', "VICTORY_MENU_FSR=$Fsr", 'VICTORY_MENU_FG_TYPE=fsr',
        "VICTORY_MENU_FRAMEGEN=$FrameGen", 'VICTORY_MENU_FPS=1000', 'VICTORY_FPS_LINE=1') + $Extra
    [IO.File]::WriteAllText((Join-Path $TestHome 'victory-settings.txt'), (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding $false))
}
