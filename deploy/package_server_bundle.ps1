param(
    [string]$OutFile = ""
)

# 在 Windows 仓库根目录按当前 HEAD 打服务器代码包。
# 只带版本库追踪内容，不含 .godot、_工作文件、*.bak 与本地缓存。
$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not (Test-Path (Join-Path $repo ".git"))) {
    throw "找不到 git 仓库：$repo"
}
$dirty = git -C $repo status --porcelain
if ($dirty) {
    Write-Warning "工作区有未提交改动，压缩包只包含 HEAD；如需包含请先提交。"
}
$sha = (git -C $repo rev-parse --short HEAD).Trim()
if (-not $OutFile) {
    $OutFile = Join-Path $repo "_工作文件\scs-src-$sha.zip"
}
$parent = Split-Path -Parent $OutFile
if (-not (Test-Path $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
}
if (Test-Path $OutFile) {
    Remove-Item -LiteralPath $OutFile -Force
}
git -C $repo archive --format=zip -o $OutFile HEAD
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $OutFile)) {
    throw "git archive 打包失败"
}
Write-Host "已打包 $OutFile ($([math]::Round((Get-Item $OutFile).Length / 1MB, 2)) MB, HEAD=$sha)"