param([string]$Save = 'open', [string]$LauncherArgs = '')
# Starts the game on a fresh copy of a save with a keys file, presses Enter through the menus, and
# returns once a scene draws (or after 10 minutes), leaving the game running. Then drive the
# character by appending lines to the keys file (<data root>\keys.txt), one key per line:
#   <key> [<hold seconds> [<after seconds>]]
# W/A/S/D move, J/L/I/K turn the camera, Enter is the pad's A. For example:
#   Add-Content <data root>\keys.txt 'W 3'        walk ahead for three seconds
#   Add-Content <data root>\keys.txt 'L 0.5 4'    turn right for half a second, four seconds from now
# and take pictures with Save-Shot.ps1. Close the game yourself when done.
. (Join-Path $PSScriptRoot 'common.ps1')
$keys = Join-Path $DataRoot 'keys.txt'
Set-Content -Path $keys -Value '' -Encoding ascii
$t0 = Start-Bench -Tag 'explore' -Save $Save -LauncherArgs "--set VICTORY_KEYS_FILE=$keys $LauncherArgs"
$p = $null
while (((Get-Date) - $t0).TotalSeconds -lt 600) {
    Start-Sleep -Seconds 3
    $p = Get-Game
    if (-not $p) { continue }
    if ($p.MainWindowTitle -match '(\d+) draws/frame') {
        $d = [int]$Matches[1]
        if ($d -gt 1000) { "scene at $([int]((Get-Date) - $t0).TotalSeconds) s: $($p.MainWindowTitle)"; break }
        if ($d -lt 200 -and ((Get-Date) - $t0).TotalSeconds -gt 40) { Add-Content -Path $keys -Value 'Enter 0.3' }
    }
}
if ($p) { Show-Game $p }
"keys file: $keys"
