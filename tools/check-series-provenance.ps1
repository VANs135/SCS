param(
    [switch]$Quiet
)

# 通规集溯源门禁：data/series/scs-1.8.json 只抽数值，条款原文在规则库
# `It_Never_Snows\数据库\通规\SCS_Series_v1.8_CN.json`。这里校验四件事：
#   1) 源库文件 sha256 没变（变了 = 源库被改/补了勘误，10 个值要逐条复核）；
#   2) 源 PDF 存在且 sha256 没变；
#   3) 源库条款数与 provenance.sourceClauseCount 一致；
#   4) provenance.ruleIds 里每个登记键都有值，且指回的条款 id 在源库里存在。
# 不校验数值本身：值是人读条款后抄进来的，机器判断不了语义。

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root

$seriesPath = 'data/series/scs-1.8.json'
$series = Get-Content $seriesPath -Raw | ConvertFrom-Json

$prov = $series.provenance
if ($null -eq $prov) {
    Write-Host "溯源缺失：$seriesPath 没有 provenance 块"
    exit 1
}

$sourceDb = Join-Path $root ([string]$prov.sourceDb)
# 源 PDF 与源库同属一套规则资料：库在 数据库\通规\，PDF 在资料库根的 文档\。
$sourceDbDir = Split-Path -Parent $sourceDb
$dbRoot = Split-Path $sourceDbDir -Parent
$libRoot = Split-Path $dbRoot -Parent
$pdfName = [string]$prov.sourcePdf
$pdfCandidates = @(
    (Join-Path (Join-Path $libRoot '文档') $pdfName),
    (Join-Path $libRoot $pdfName),
    (Join-Path $dbRoot $pdfName)
)
$pdfPath = @($pdfCandidates | Where-Object { Test-Path -LiteralPath $_ }) | Select-Object -First 1
if (-not $pdfPath) { $pdfPath = $pdfCandidates[0] }
$problems = New-Object System.Collections.Generic.List[string]

function Test-Sha256([string]$path, [string]$label, [string]$want) {
    if (-not (Test-Path -LiteralPath $path)) {
        $script:problems.Add("$label 不存在：$path")
        return
    }
    $sha = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower()
    if ($sha -ne $want.ToLower()) {
        $script:problems.Add("$label sha256 变了：记 $want / 现 $sha")
    }
}

Test-Sha256 $sourceDb '源库' ([string]$prov.sourceDbSha256)
Test-Sha256 $pdfPath '源 PDF' ([string]$prov.sourcePdfSha256)

if (Test-Path -LiteralPath $sourceDb) {
    $db = Get-Content -LiteralPath $sourceDb -Raw | ConvertFrom-Json
    $clauseCount = @($db.clauses).Count
    if ([int]$prov.sourceClauseCount -ne $clauseCount) {
        $problems.Add("源库条款数变了：记 $($prov.sourceClauseCount) / 现 $clauseCount（需复核登记值）")
    }
    $ids = @($db.clauses | ForEach-Object { [string]$_.id })
    foreach ($p in $prov.ruleIds.PSObject.Properties) {
        $key = [string]$p.Name
        $clause = [string]$p.Value
        if (-not ($series.values.PSObject.Properties.Name -contains $key)) {
            $problems.Add("ruleIds 指向的登记键不在 values 里：$key")
        }
        if ($ids -notcontains $clause) {
            $problems.Add("ruleIds 指回的条款不在源库里：$key -> $clause")
        }
    }
    $unmapped = @($series.values.PSObject.Properties.Name | Where-Object {
        -not ($prov.ruleIds.PSObject.Properties.Name -contains $_)
    })
    foreach ($k in $unmapped) {
        $problems.Add("登记键没有条款出处：$k")
    }
}

if ($problems.Count -eq 0) {
    if (-not $Quiet) {
        Write-Host "通规溯源通过：源库/源 PDF sha256 一致、条款数 $($prov.sourceClauseCount)、$(@($series.values.PSObject.Properties).Count) 个登记键都指回存在的条款"
    }
    exit 0
} else {
    Write-Host ("通规溯源问题 {0} 条：" -f $problems.Count)
    $problems | ForEach-Object { Write-Host "  - $_" }
    exit 1
}
