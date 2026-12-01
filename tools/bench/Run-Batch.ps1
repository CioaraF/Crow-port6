param(
    [string]$Name = 'ab',
    [int]$Measure = 120,
    [string]$Save = 'open',
    # F1's FSR scale: quality (the title's own FSR 4), quality-amd (AMD's PC FSR at the same
    # 1280 x 720), balanced, performance.
    [string]$Fsr = 'quality-amd',
    [int]$FrameGen = 0
)
# An A/B batch: one Measure-Run per variant, one after the other, each on a fresh copy of the save.
# The base runs twice (first and last) so that the drift between runs shows. Edit $runs: each value
# is the extra `play` arguments of one variant.
#
# After a new build, run one throwaway run first: the first start of a new exe is slow (pipelines
# made by the driver on first use), and the bench turns the launcher's warm-up restart off.
#
# Reading the result: runs of the same scene differ by about 5 % (the opening cutscene is not
# aligned between runs), so compare the median fps of runs whose median draws/frame fall in the
# same band (for the house interior: 4000-6000 or 6000-8500), and look at the screenshots.
. (Join-Path $PSScriptRoot 'common.ps1')
Set-BenchSettings -Fsr $Fsr -FrameGen $FrameGen

$runs = [ordered]@{
    'base'  = ''
    'test'  = '--set VICTORY_FRONT_FAST=1'
    'base2' = ''
}
foreach ($k in $runs.Keys) {
    "== $Name-$k : $($runs[$k])"
    # (An empty -LauncherArgs is dropped by powershell -File and the run fails: pass it only when set.)
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'Measure-Run.ps1'), '-Tag', "$Name-$k", '-Save', $Save, '-Measure', $Measure)
    if ($runs[$k]) { $a += @('-LauncherArgs', $runs[$k]) }
    & powershell @a | Where-Object { $_ -match '^(a|b) n=|exited|no scene|already|^log:' }
}
