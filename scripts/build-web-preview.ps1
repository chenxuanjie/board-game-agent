#requires -Version 7.0
# Build Flutter and the shared TV interface using the live app catalog.
[CmdletBinding()]
param(
    [string]$Builder = (Join-Path $HOME '.codex/skills/flutter-app-delivery/scripts/flutter-release.ps1')
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$tv = Join-Path $root 'tv-web'
if (-not (Test-Path -LiteralPath $Builder -PathType Leaf)) {
    throw "Missing Flutter release wrapper: $Builder"
}
if (-not (Test-Path -LiteralPath (Join-Path $tv 'node_modules/.bin/vite.cmd'))) {
    npm --prefix $tv ci --no-audit --no-fund
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
}
pwsh -NoProfile -File $Builder web -Project $root
if ($LASTEXITCODE) { exit $LASTEXITCODE }
npm --prefix $tv run build -- --emptyOutDir
exit $LASTEXITCODE
