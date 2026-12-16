param(
    [string]$OutFile = ""
)

# Package the current HEAD for the Linux server.
# Uses git archive so .godot, _working files, *.bak and local caches are excluded.
$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not (Test-Path (Join-Path $repo ".git"))) {
    throw "git repository not found: $repo"
}
$dirty = git -C $repo status --porcelain
if ($dirty) {
    Write-Warning "Working tree has uncommitted changes; archive only includes HEAD."
}
$sha = (git -C $repo rev-parse --short HEAD).Trim()
if (-not $OutFile) {
    # Avoid a non-ASCII literal here: Windows PowerShell 5.1 reads BOM-less
    # scripts as ANSI and would mangle the workspace folder name.
    $workName = "_" + [char]0x5DE5 + [char]0x4F5C + [char]0x6587 + [char]0x4EF6
    $OutFile = Join-Path (Join-Path $repo $workName) "scs-src-$sha.zip"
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
    throw "git archive failed"
}
$sizeMb = [math]::Round((Get-Item $OutFile).Length / 1MB, 2)
Write-Host "Bundle: $OutFile ($sizeMb MB, HEAD=$sha)"