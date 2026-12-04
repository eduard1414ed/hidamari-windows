# Windows 1.2 (stage 7): compiles every shader of Hidamari/Wall/wall.hlsl as the app does (d3dcompiler_47, optimisation
# level 3, shader model 4.0), with Windows' own fxc.exe, which uses the same compiler. A Mac has no HLSL compiler, so this
# is where a mistake in the shader shows first, before any package is built.
#
# The still and the moving shaders of 1.1.1 (tag windows-stage-6.1) are compiled too: the code of the old scenes must come
# out byte for byte the same, only the New Year scenes (WALL_NEWYEAR) are new. Each shader's assembly listing is kept, with
# its instruction count, for the frame cost.
#
#   ci/shaders.ps1 <results folder> [<old tag>]
param([string]$Out = 'results-shaders', [string]$OldTag = 'windows-stage-6.1')
$ErrorActionPreference = 'Stop'

$fxc = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin\*\x64\fxc.exe' -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1
if (-not $fxc) { throw 'fxc.exe not found (Windows SDK)' }
New-Item -ItemType Directory -Force $Out | Out-Null
$new = (Resolve-Path 'Hidamari/Wall/wall.hlsl').Path
$old = Join-Path (Resolve-Path $Out).Path 'wall-old.hlsl'
git fetch -q --depth 1 origin "refs/tags/${OldTag}:refs/tags/${OldTag}"
cmd /c "git show ${OldTag}:Hidamari/Wall/wall.hlsl > `"$old`""
if ($LASTEXITCODE -ne 0) { throw "could not read wall.hlsl of $OldTag" }

# name, define, entry, profile; `same`: the old file must give the same bytes
$shaders = @(
    @{ n = 'wall-vs';         d = '';               e = 'wallVertex';          t = 'vs_4_0'; same = $true },
    @{ n = 'wall-ps';         d = '';               e = 'wallFragment';        t = 'ps_4_0'; same = $true },
    @{ n = 'tree-vs';         d = '';               e = 'treeMapVertex';       t = 'vs_4_0'; same = $true },
    @{ n = 'tree-ps';         d = '';               e = 'treeMapFragment';     t = 'ps_4_0'; same = $true },
    @{ n = 'moving-ps';       d = 'WALL_MOVING=1';  e = 'wallFragment';        t = 'ps_4_0'; same = $true },
    @{ n = 'rig-vs';          d = 'WALL_MOVING=1';  e = 'rigVertex';           t = 'vs_4_0'; same = $true },
    @{ n = 'rig-ps';          d = 'WALL_MOVING=1';  e = 'rigFragment';         t = 'ps_4_0'; same = $true },
    @{ n = 'ficus-vs';        d = 'WALL_MOVING=1';  e = 'ficusVertex';         t = 'vs_4_0'; same = $true },
    @{ n = 'ficus-ps';        d = 'WALL_MOVING=1';  e = 'ficusFragment';       t = 'ps_4_0'; same = $true },
    @{ n = 'newyear-ps';      d = 'WALL_NEWYEAR=1'; e = 'wallFragment';        t = 'ps_4_0'; same = $false },
    @{ n = 'ny-spots-ps';     d = 'WALL_NEWYEAR=1'; e = 'nySpotsFragment';     t = 'ps_4_0'; same = $false },
    @{ n = 'ny-cells-ps';     d = 'WALL_NEWYEAR=1'; e = 'nySpotCellsFragment'; t = 'ps_4_0'; same = $false }
)

function Compile($src, $s, $tag) {
    $bin = Join-Path $Out "$($s.n)$tag.cso"; $asm = Join-Path $Out "$($s.n)$tag.asm"
    $a = @('/nologo', '/T', $s.t, '/E', $s.e, '/O3', '/Fo', $bin, '/Fc', $asm)
    if ($s.d) { $a += @('/D', $s.d) }
    $text = & $fxc.FullName @a $src 2>&1 | Out-String
    return @{ ok = ($LASTEXITCODE -eq 0); text = $text.Trim(); bin = $bin; asm = $asm }
}

$lines = @('## Shaders (ci/shaders.ps1)', '', "fxc: $($fxc.FullName)", '',
    '| Shader | Compiles | Instructions | Same bytes as 1.1.1 |', '|---|---|---|---|')
$bad = 0
foreach ($s in $shaders) {
    $r = Compile $new $s ''
    $count = '-'; $same = '-'
    if ($r.ok) {
        $m = Select-String -Path $r.asm -Pattern 'Approximately (\d+) instruction slots used' | Select-Object -Last 1
        if ($m) { $count = $m.Matches[0].Groups[1].Value }
        if ($s.same) {
            $o = Compile $old $s '-old'
            if (-not $o.ok) { $same = 'old did not compile' }
            else {
                $h1 = (Get-FileHash $r.bin -Algorithm SHA256).Hash; $h2 = (Get-FileHash $o.bin -Algorithm SHA256).Hash
                $same = if ($h1 -eq $h2) { 'yes' } else { 'NO' }
                if ($h1 -ne $h2) { $bad++ }
            }
        }
    } else { $bad++ }
    $lines += "| $($s.n) ($($s.e)$(if ($s.d) { ', ' + $s.d })) | $(if ($r.ok) { 'yes' } else { 'NO' }) | $count | $same |"
    if ($r.text) { Set-Content -Path (Join-Path $Out "$($s.n).log") -Value $r.text -Encoding utf8 }
    if (-not $r.ok) { Write-Host "::error::$($s.n) did not compile:`n$($r.text)" }
}
$lines += ''
$lines += $(if ($bad -eq 0) { 'All compile; the old scenes'' shaders are the same bytes as in 1.1.1.' } else { "$bad problem(s)." })
$lines | Set-Content -Path (Join-Path $Out 'report.md') -Encoding utf8
if ($env:GITHUB_STEP_SUMMARY) { $lines | Add-Content $env:GITHUB_STEP_SUMMARY }
$lines | ForEach-Object { Write-Host $_ }
if ($bad -ne 0) { exit 1 }
