# Prefill check for glimmer_worker.exe: identical final-row logits and prefill tok/s.
# Runs the serving prefill (PFL command) on a fixed synthetic prompt, 100, 1000 and 40000 tokens, twice each (the first
# pass warms up), writes the final-row fp32 logits per length and prints one line per length:
#   <tag> short n=1000 ms=... tok/s=... sha=<first 16 of SHA256>
# Same sha across two builds = bit-identical logits. Stop any running Ember server first (VRAM).
param(
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][string]$Model,
    [Parameter(Mandatory)][string]$Tag,
    [int]$Ctx = 65536,
    [string]$OutDir = (Join-Path $env:TEMP 'pfl')
)
New-Item -ItemType Directory -Force $OutDir | Out-Null
function Get-PflIds([int]$n) { (0..($n - 1) | ForEach-Object { (($_ * 7919 + 13) % 150000) + 1000 }) -join ' ' }
$runs = @(
    @{ name = 'tiny';  n = 100 },   # one chunk of 98 rows: the 256-row tile's upper half is skipped
    @{ name = 'short'; n = 1000 },
    @{ name = 'long';  n = 40000 }
)
$cmds = foreach ($r in $runs) {
    $ids = Get-PflIds $r.n
    "PFL $(Join-Path $OutDir "$Tag-$($r.name)-warm.bin") $ids"
    "PFL $(Join-Path $OutDir "$Tag-$($r.name).bin") $ids"
}
$cmds += 'QUIT'
$done = @($cmds | & $Exe $Model $Ctx 2>$null | Where-Object { $_ -like 'PFL_DONE*' })
if ($done.Count -ne 2 * $runs.Count) { Write-Output "$Tag FAILED: $($done.Count) of $(2 * $runs.Count) PFL_DONE lines"; exit 1 }
for ($i = 0; $i -lt $runs.Count; ++$i) {
    $r = $runs[$i]
    $f = $done[2 * $i + 1] -split ' '
    $ms = [double]$f[2]
    $sha = (Get-FileHash (Join-Path $OutDir "$Tag-$($r.name).bin") -Algorithm SHA256).Hash.Substring(0, 16)
    $warm = (Get-FileHash (Join-Path $OutDir "$Tag-$($r.name)-warm.bin") -Algorithm SHA256).Hash.Substring(0, 16)
    $rep = if ($warm -eq $sha) { '' } else { ' NONDETERMINISTIC(warm sha differs)' }
    Write-Output ("{0} {1} n={2} ms={3:F1} tok/s={4:F0} sha={5}{6}" -f $Tag, $r.name, $f[1], $ms, ([double]$f[1] * 1000 / $ms), $sha, $rep)
}
