# VoltX v2.0 — Windows Optimizer (Created by Abdool / عبدول)
# Usage: irm https://raw.githubusercontent.com/abdabdo20/Abdool/main/install.ps1 | iex

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$RepoOwner  = 'abdabdo20'
$RepoName   = 'Abdool'
$Branch     = 'main'
$BaseUrl    = "https://raw.githubusercontent.com/$RepoOwner/$RepoName/$Branch"
$InstallDir = Join-Path $env:LOCALAPPDATA 'VoltX\app'

if (-not (Test-Path $InstallDir)) {
    New-Item -Path $InstallDir -ItemType Directory -Force | Out-Null
}

Write-Host 'Downloading VoltX v2.0 (Created by Abdool / عبدول)...' -ForegroundColor Cyan

$files = @('VoltX.ps1', 'Tweaks.ps1', 'Run-VoltX.bat', 'README.md')
foreach ($file in $files) {
    $url = "$BaseUrl/$file"
    $dest = Join-Path $InstallDir $file
    Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
}

Write-Host 'VoltX v2.0 downloaded! Starting...' -ForegroundColor Green

$mainScript = Join-Path $InstallDir 'VoltX.ps1'
Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$mainScript`""
