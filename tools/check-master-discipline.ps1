param(
    [switch]$Quiet
)

# SCS 母版纪律门禁（照 OCS_EASTERN 的 check-master-discipline.ps1，R7 口径）。
#
# 判据：L2（scripts/works/<work>/**）是"作品母版"，派生新剧本时不许改它一行。
# 所以 L2 里不得出现：
#   1) 本作品的剧本号（以 work.json 的 scenarios 清单为准，逐字比对，避开格号误报）；
#   2) 具体年份（1939–1945）；
#   3) 带剧本号的模块文件名（如 5_4、scenario_2_1）。
# 默认剧本、剧本清单、增援表这类"取值"必须住在 D 数据包（data/works/<work>/work.json）。
#
# 同时校验装配声明：
#   - work.json 必须声明 modules.profile，且该文件在 scripts/works/<work>/ 下、真实存在；
#   - 声明了 modules 的其他键，值也必须是存在的 .gd 文件；
#   - 有地图的作品必须给出 defaultScenario，且该剧本数据能在 data/works/<work>/ 找到。
#
# 豁免：docs/master-whitelist.txt，一行一个 `文件|原因`，只能减不能增；
# 未命中的豁免按违规报出来。

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root

$violations = New-Object System.Collections.Generic.List[string]

$workDirs = Get-ChildItem 'data/works' -Directory | Select-Object -ExpandProperty Name
foreach ($dir in $workDirs) {
    $workJson = "data/works/$dir/work.json"
    if (-not (Test-Path $workJson)) { continue }
    $wd = Get-Content $workJson -Raw | ConvertFrom-Json

    # ------------------------------------------------------------ L2 文本扫描
    $scenarioIds = @()
    if ($null -ne $wd.scenarios) { $scenarioIds = @($wd.scenarios | ForEach-Object { [string]$_ }) }
    $l2 = @()
    if (Test-Path "scripts/works/$dir") {
        $l2 = Get-ChildItem "scripts/works/$dir" -File -Filter *.gd
    }

    foreach ($f in $l2) {
        $rel = $f.FullName.Substring($root.Length + 1) -replace '\\', '/'
        $text = Get-Content $f.FullName -Raw

        foreach ($sid in $scenarioIds) {
            # 只认带引号的剧本号字面量，且要求整个引号内容就是这个剧本号
            if ($text -match ('"' + [regex]::Escape($sid) + '"')) {
                $violations.Add("L2 里出现剧本号 `"$sid`"：$rel|$rel")
            }
        }

        foreach ($m in [regex]::Matches($text, '\b(19(3[9]|[4][0-5]))\b')) {
            $line = ($text.Substring(0, $m.Index) -split "`n").Count
            $violations.Add("L2 里出现具体年份 $($m.Value)：$rel`:$line|$rel")
        }

        if ((Split-Path $f.FullName -Leaf) -match '(\d+)_(\d+)') {
            $violations.Add("L2 文件名带剧本号：$rel|$rel")
        }
    }

    # ------------------------------------------------------------ 装配声明
    $mods = $wd.modules
    if ($null -eq $mods -or -not ($mods.PSObject.Properties.Name -contains 'profile')) {
        $violations.Add("work.json 缺 modules.profile：$workJson|$workJson")
        continue
    }
    foreach ($p in $mods.PSObject.Properties) {
        $path = [string]$p.Value
        if ($path -notmatch '\.gd$') {
            $violations.Add("modules.$($p.Name) 不是 .gd：$workJson|$workJson")
            continue
        }
        $rel = $path -replace 'res://', ''
        if (-not (Test-Path $rel)) {
            $violations.Add("modules.$($p.Name) 指向不存在的文件：$rel|$workJson")
        }
        if ($rel -notlike "scripts/works/$dir/*") {
            $violations.Add("modules.$($p.Name) 不在本作品目录：$rel|$workJson")
        }
    }

    $hasMap = Test-Path "data/works/$dir/map.json"
    if (-not $hasMap) { continue }
    if ($null -eq $wd.defaultScenario -or [string]$wd.defaultScenario -eq '') {
        $violations.Add("有地图但没给 defaultScenario：$workJson|$workJson")
        continue
    }
    $sid = [string]$wd.defaultScenario
    $scen = "data/works/$dir/scenario_" + ($sid -replace '\.', '_') + ".json"
    if (-not (Test-Path $scen)) {
        $violations.Add("defaultScenario 指向不存在的剧本数据：$scen|$workJson")
    }
}

# ---------------------------------------------------------------- 豁免
$whitePath = Join-Path $root 'docs/master-whitelist.txt'
$whitelist = @()
if (Test-Path $whitePath) {
    $whitelist = Get-Content $whitePath |
        ForEach-Object { ($_ -replace '#.*', '').Trim() } |
        Where-Object { $_ -ne '' }
}
$used = @{}
$kept = New-Object System.Collections.Generic.List[string]
foreach ($v in $violations) {
    $src = ($v -split '\|')[1]
    if ($whitelist -contains $src) {
        $used[$src] = 1 + [int]$used[$src]
        continue
    }
    $kept.Add(($v -split '\|')[0])
}
foreach ($w in $whitelist) {
    if (-not $used.ContainsKey($w)) {
        $kept.Add("过期豁免（未命中）：$w")
    }
}

if ($kept.Count -eq 0) {
    if (-not $Quiet) {
        Write-Host "母版纪律通过：L2 无剧本号/年份/单剧本文件名；装配声明齐；默认剧本来自数据"
    }
    exit 0
} else {
    Write-Host ("母版纪律违规 {0} 条：" -f $kept.Count)
    $kept | ForEach-Object { Write-Host "  - $_" }
    exit 1
}
