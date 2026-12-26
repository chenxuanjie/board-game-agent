#requires -Version 7.0
# Invoked by flutter-app-delivery after Flutter Web and before verification.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root 'tv-web'
$work = Join-Path $root 'build/tv-frontend'
$web = Join-Path $root 'build/web'
$output = Join-Path $web 'tv'
foreach ($file in 'index.html', 'tv-fullscreen.js', 'assets/assets/fonts/NotoSansSC-Variable.ttf') {
    if ((Get-Item -LiteralPath (Join-Path $web $file)).Length -eq 0) {
        throw "Empty Flutter Web resource: $file"
    }
}

# Keep npm ci away from the development server's node_modules on Windows.
New-Item -ItemType Directory -Force -Path $work | Out-Null
$inputs = Get-ChildItem -LiteralPath $source -File | Where-Object {
    $_.Extension -in '.tsx', '.ts', '.css', '.html', '.json'
}
foreach ($file in Get-ChildItem -LiteralPath $work -File) {
    if ($file.Extension -in '.tsx', '.ts', '.css', '.html', '.json' -and $file.Name -notin $inputs.Name) {
        Remove-Item -LiteralPath $file.FullName
    }
}
$inputs | Copy-Item -Destination $work -Force
npm --prefix $work ci --include=dev --prefer-offline --no-audit --no-fund
if ($LASTEXITCODE) { exit $LASTEXITCODE }
npm --prefix $work run build -- --outDir $output --emptyOutDir
if ($LASTEXITCODE) { exit $LASTEXITCODE }

$html = Get-Content -LiteralPath (Join-Path $output 'index.html') -Raw
foreach ($ext in 'js', 'css') {
    $pattern = '(?:src|href)="/tv/(assets/[\w.-]+\.' + $ext + ')"'
    $assets = [regex]::Matches($html, $pattern)
    if (!$assets.Count) { throw "Missing TV $ext reference in index.html" }
    foreach ($asset in $assets) {
        $path = $asset.Groups[1].Value
        if ((Get-Item -LiteralPath (Join-Path $output $path)).Length -eq 0) {
            throw "Empty TV resource: $path"
        }
    }
}
if (Test-Path -LiteralPath (Join-Path $output 'preview.json')) {
    throw 'TV release must not contain the development catalog.'
}
Write-Host "Verified TV Web assets: $output"
