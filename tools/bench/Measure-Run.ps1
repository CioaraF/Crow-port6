param(
    [string]$Tag = 'run',
    # A folder in <data root>\saves-pristine, copied fresh for every run.
    [string]$Save = 'open',
    # Seconds to wait for the first scene (shaders may still be made on a first run).
    [int]$WaitScene = 600,
    # Seconds measured once a scene draws.
    [int]$Measure = 120,
    # Frame generation switched off from the F1 menu halfway (2X -> OFF): the row of FRAME
    # GENERATION counted from the top. -1: no switch, one phase only.
    [int]$FgToggleDown = -1,
    # Extra arguments for `play`, e.g. '--set VICTORY_SOME_SWITCH=1'.
    [string]$LauncherArgs = ''
)
# One hands-off measurement: a fresh copy of a save, the game started with the test home, menus
# passed with Enter until a scene draws, then $Measure seconds sampled from the window title every
# 2 s. Screenshots: <tag>-scene (first scene), <tag>-a (25 s in), <tag>-b (near the end).
# Output in <data root>\bench-results: <tag>.csv (every sample), <tag>.log (the game's log), and
# one summary line per phase:
#   a n=..  rendered fps mean .. median ..  shown mean ..  ms median .. p90 ..  draws median ..
. (Join-Path $PSScriptRoot 'common.ps1')

$started = Start-Bench -Tag $Tag -Save $Save -LauncherArgs $LauncherArgs
$samples = New-Object System.Collections.Generic.List[object]
$sceneAt = $null; $phase = 'a'; $toggled = $false
while ($true) {
    Start-Sleep -Seconds 2
    $p = Get-Game
    $el = [int]((Get-Date) - $started).TotalSeconds
    if (-not $p) { if ($el -gt 45) { 'the game exited'; break } else { continue } }
    $title = $p.MainWindowTitle
    if ($title -match '(\d+) fps (?:\(frame gen (\d+) fps\) )?([\d.]+) ms/frame.*?(\d+) draws/frame') {
        $fg = if ($Matches[2]) { [int]$Matches[2] } else { 0 }
        $fps = [int]$Matches[1]; $ms = [double]$Matches[3]; $draws = [int]$Matches[4]
        $gpu = if ($title -match 'gpu 3D (\d+)%') { [int]$Matches[1] } else { -1 }
        $s = [pscustomobject]@{ t = $el; phase = $phase; fps = $fps; shown = $fg; ms = $ms; draws = $draws; gpu = $gpu; privGB = [math]::Round($p.PrivateMemorySize64 / 1GB, 1) }
        $samples.Add($s)
        if (-not $sceneAt -and $s.draws -gt 1000) { $sceneAt = $el; Save-Shot "$Out\$Tag-scene.png" }
        # Title screen and "press A" prompts: Enter (the stand-in pad's A) every 6 s.
        if (-not $sceneAt -and $s.draws -lt 200 -and $el -ge 40 -and ($el % 6) -lt 2) { Show-Game $p; [CrowWin]::Press(0x0D) }
    }
    if ($sceneAt) {
        $since = $el - $sceneAt
        if ($since -ge 25 -and -not (Test-Path "$Out\$Tag-a.png")) { Save-Shot "$Out\$Tag-a.png" }
        if ($FgToggleDown -ge 0 -and -not $toggled -and $since -ge $Measure / 2) {
            Show-Game $p; [CrowWin]::Press(0x70); Start-Sleep -Milliseconds 700
            for ($k = 0; $k -lt $FgToggleDown; $k++) { [CrowWin]::Press(0x28) }
            [CrowWin]::Press(0x25); Start-Sleep -Milliseconds 700; Save-Shot "$Out\$Tag-menu.png"; [CrowWin]::Press(0x70)
            $toggled = $true; $phase = 'b'
        }
        if ($since -ge $Measure - 6 -and -not (Test-Path "$Out\$Tag-b.png")) { Save-Shot "$Out\$Tag-b.png" }
        if ($since -ge $Measure) { break }
    }
    if (-not $sceneAt -and $el -gt $WaitScene) { 'no scene within the wait'; Save-Shot "$Out\$Tag-noscene.png"; break }
}
Get-Process $ProcName -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 3
$samples | Export-Csv -NoTypeInformation "$Out\$Tag.csv"
$log = Get-ChildItem (Join-Path $TestHome "logs\$ProcName-play-*.log") -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $started } | Sort-Object LastWriteTime | Select-Object -Last 1
if ($log) { Copy-Item $log.FullName "$Out\$Tag.log"; "log: $Out\$Tag.log" }
"tag=$Tag save=$Save samples=$($samples.Count) sceneAt=$sceneAt"
foreach ($ph in 'a', 'b') {
    # From 10 s after the first scene, scene frames only (loading screens draw a few hundred).
    $sel = @($samples | Where-Object { $sceneAt -and $_.t -ge $sceneAt + 10 -and $_.phase -eq $ph -and $_.draws -gt 500 })
    if ($sel.Count -gt 2) {
        $ms = $sel.ms | Sort-Object
        "{0} n={1,2}  rendered fps mean {2:N1} median {3:N1}  shown mean {4:N1}  ms median {5} p90 {6}  draws median {7}  private max {8} GB  gpu3D mean {9:N0}%" -f $ph, $sel.Count,
            (($sel.fps | Measure-Object -Average).Average), (1000 / $ms[[int]($ms.Count / 2)]), (($sel.shown | Measure-Object -Average).Average),
            $ms[[int]($ms.Count / 2)], $ms[[int][math]::Min($ms.Count - 1, [math]::Floor($ms.Count * 0.9))],
            (($sel.draws | Sort-Object)[[int]($sel.Count / 2)]), (($sel.privGB | Measure-Object -Maximum).Maximum), (($sel.gpu | Measure-Object -Average).Average)
    }
}
