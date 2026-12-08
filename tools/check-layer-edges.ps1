param(
    [switch]$Quiet
)

# SCS 层界门禁（照 OCS_EASTERN 的 check-layers.ps1 口径，按本工程目录改名）。
#
#   L1 通规：scripts/core/**，外加两份共享契约（scripts/works/work_profile.gd、
#      scripts/works/barrage_system.gd）——它们对任何作品一视同仁，不含作品名。
#   L2 作品：scripts/works/<work>/**
#   D 数据：data/**
#   X 外壳：scripts/app.gd、scripts/board.gd、scripts/menu*.gd、scripts/ai/**
#     （AI 是规则消费者，只能读 state；扫它只为把它的 preload 边纳入统计）
#
# 依赖方向单向：L2 -> L1 允许；L1 不得引用任何 L2；L2 不得引用别的 L2。
# 唯一豁免：scripts/core/work_registry.gd 是装配根（工厂必须知道有哪些作品），
# 登记在 docs/gate-whitelist.txt，只能减不能增。

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root

function GetWorkIds() {
    $ids = @()
    foreach ($dir in @('scripts/works', 'data/works')) {
        if (Test-Path $dir) {
            $ids += Get-ChildItem $dir -Directory | Select-Object -ExpandProperty Name
        }
    }
    return $ids | Sort-Object -Unique
}

$workIds = GetWorkIds

function GetLayer([string]$rel) {
    $rel = $rel -replace '\\', '/'
    if ($rel -like 'scripts/core/*') { return 'L1' }
    if ($rel -eq 'scripts/works/barrage_system.gd') { return 'L1' }
    if ($rel -eq 'scripts/works/work_profile.gd') { return 'L1' }
    foreach ($id in $workIds) {
        if ($rel -like "scripts/works/$id/*") { return "L2:$id" }
    }
    if ($rel -like 'data/*') { return 'D' }
    if ($rel -like 'scripts/app.gd' -or $rel -like 'scripts/board.gd' -or $rel -like 'scripts/menu*.gd') { return 'X' }
    if ($rel -like 'scripts/ai/*') { return 'X' }
    if ($rel -like 'tests/*') { return 'T' }
    return 'O'
}

$violations = New-Object System.Collections.Generic.List[string]
$stats = @{}

Get-ChildItem -Recurse -File -Filter *.gd | Where-Object { $_.FullName -notmatch '\\\.godot\\' } | ForEach-Object {
    $rel = $_.FullName.Substring($root.Length + 1) -replace '\\', '/'
    $src = GetLayer $rel
    if ($src -notin @('L1', 'X') -and $src -notlike 'L2:*') { return }

    $text = Get-Content $_.FullName -Raw
    foreach ($m in [regex]::Matches($text, 'res://([^"''\)\s]+\.gd)')) {
        $target = $m.Groups[1].Value
        $dst = GetLayer $target
        $key = "$src -> $dst"
        $stats[$key] = 1 + [int]$stats[$key]

        if ($src -eq 'L1' -and $dst -like 'L2:*') {
            $violations.Add("L1 不得引用 L2：$rel -> $target|$rel")
        }
        if ($src -like 'L2:*' -and $dst -like 'L2:*' -and $src -ne $dst) {
            $violations.Add("作品之间不得互相引用：$rel -> $target|$rel")
        }
    }
}

if (-not $Quiet) {
    Write-Host '=== 层间 preload 边 ==='
    $stats.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object {
        Write-Host ("{0,4}  {1}" -f $_.Value, $_.Key)
    }
}

# 系列文件归属：只住在 data/series，只能由人维护。
#   1) 登记表必须在位；
#   2) 通规表副本不得出现在别处；
#   3) 导入脚本不得写 data/series（作品导入器只产出 data/works/<work>）。
$seriesDir = Join-Path $root 'data\series'
if (-not (Test-Path (Join-Path $seriesDir 'scs-1.8.json'))) {
    $violations.Add('缺系列登记表：data/series/scs-1.8.json')
}
Get-ChildItem -Recurse -File -Filter 'scs-1.8-*.json' -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notlike "$seriesDir*" } |
    ForEach-Object { $violations.Add("通规表不在 data/series：$($_.FullName)") }
Get-ChildItem (Join-Path $root 'tools') -Recurse -File -Filter *.py -ErrorAction SilentlyContinue |
    Select-String -Pattern 'write_json\([^)]*series' |
    ForEach-Object { $violations.Add("导入脚本不得写系列文件：$($_.Filename):$($_.LineNumber)") }

# 豁免清单：docs/gate-whitelist.txt，一行一个源文件，只能减不能增。
# 未命中的豁免按违规报出来（过期豁免等于藏了一条真违规）。
$whitePath = Join-Path $root 'docs\gate-whitelist.txt'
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
    $note = if ($used.Count -gt 0) { "（豁免 $($used.Count) 处）" } else { '' }
    Write-Host "层界检查通过：L1 不引用 L2，作品之间不互引，系列文件只在 data/series 且无导入脚本写它$note"
    exit 0
} else {
    Write-Host ("层界违规 {0} 条：" -f $kept.Count)
    $kept | ForEach-Object { Write-Host "  - $_" }
    exit 1
}
