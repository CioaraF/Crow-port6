param([string]$Name = 'explore')
# A picture of the game's window alone (half size) in <data root>\bench-results\<name>.png, and
# the window title (frame rate, frame time, draws, memory).
. (Join-Path $PSScriptRoot 'common.ps1')
$p = Get-Game
if (-not $p) { 'no game running'; exit 1 }
Save-Shot "$Out\$Name.png" -Window
"$Out\$Name.png"
$p.MainWindowTitle
