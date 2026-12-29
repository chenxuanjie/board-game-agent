#requires -Version 7.0
# Build Flutter and the shared TV interface using the live app catalog.
[CmdletBinding()]
param(
    [switch]$Preview,
    [string]$Builder = (Join-Path $HOME '.codex/skills/flutter-app-delivery/scripts/flutter-release.ps1')
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$arguments = @('web', '-Project', $root)
if ($Preview) { $arguments += '-Preview' }
$started = [DateTime]::UtcNow
pwsh -NoProfile -File $Builder @arguments
if ($LASTEXITCODE) { exit $LASTEXITCODE }
# Compatibility with older or custom wrappers without web.postBuildScript.
$entry = Get-Item -LiteralPath (Join-Path $root 'build/web/tv/index.html') -ErrorAction SilentlyContinue
if (!$entry -or $entry.LastWriteTimeUtc -lt $started) {
    pwsh -NoProfile -File (Join-Path $PSScriptRoot 'build-tv-web.ps1')
    exit $LASTEXITCODE
}
