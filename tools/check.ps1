# Runs every local check a change must pass, in order, and prints a summary.
#   powershell -ExecutionPolicy Bypass -File tools\check.ps1          all six checks
#   powershell -ExecutionPolicy Bypass -File tools\check.ps1 -Quick   format, clippy (release features), tests, policy
# Exit code 0 only when every check passed. The CI on GitHub runs clippy and the tests (.github/workflows/ci.yml).
# The format check is reported but not counted: the upstream code is not rustfmt-clean as received (about 6,000
# places in 233 files on 2026-12-01), so it fails until someone formats the whole tree in a commit of its own.
# Check the files you changed with `rustfmt --check --edition 2024 <file>`.
param([switch]$Quick)
$ErrorActionPreference = 'Continue'
Set-Location (Split-Path -Parent $PSScriptRoot)
$checks = [ordered]@{
    'format'                 = 'cargo fmt --all --check'
    'clippy'                 = 'cargo clippy --workspace --all-targets --locked -- -D warnings'
    'clippy (diagnostics)'   = 'cargo clippy --workspace --all-targets --all-features --locked -- -D warnings'
    'tests'                  = 'cargo test --workspace --locked'
    'tests (diagnostics)'    = 'cargo test --workspace --all-features --locked -- --test-threads=1'
    'asset policy'           = 'cargo run --locked -q -p xtask -- policy'
}
if ($Quick) { $checks.Remove('clippy (diagnostics)'); $checks.Remove('tests (diagnostics)') }
$results = [ordered]@{}
foreach ($name in $checks.Keys) {
    Write-Host "== $name : $($checks[$name])"
    $t0 = Get-Date
    if ($name -eq 'format') { & cmd.exe /c "$($checks[$name]) >nul 2>&1" } else { & cmd.exe /c $checks[$name] }
    $ok = $LASTEXITCODE -eq 0
    $verdict = if ($ok) { 'pass' } elseif ($name -eq 'format') { 'differs (not counted, see the top of this script)' } else { 'FAIL' }
    $results[$name] = '{0} ({1:N0} s)' -f $verdict, ((Get-Date) - $t0).TotalSeconds
}
Write-Host ''
Write-Host 'Summary:'
foreach ($name in $results.Keys) { Write-Host ('  {0,-22} {1}' -f $name, $results[$name]) }
if ($results.Values | Where-Object { $_ -like 'FAIL*' }) { exit 1 } else { exit 0 }
