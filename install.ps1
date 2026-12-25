# Abdool (عبدول) Windows Optimizer — One-Line Installer
# Usage: irm https://raw.githubusercontent.com/abdabdo20/Abdool/main/install.ps1 | iex

$ErrorActionPreference = 'Stop'

# Ensure TLS 1.2 for PowerShell 5.1 downloads
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$RepoOwner  = 'abdabdo20'
$RepoName   = 'Abdool'
$Branch     = 'main'
$BaseUrl    = "https://raw.githubusercontent.com/$RepoOwner/$RepoName/$Branch"
$InstallDir = Join-Path $env:LOCALAPPDATA 'Abdool\app'

if (-not (Test-Path $InstallDir)) {
    New-Item -Path $InstallDir -ItemType Directory -Force | Out-Null
}

Write-Host 'Downloading Abdool...' -ForegroundColor Cyan

$files = @('Abdool.ps1', 'Tweaks.ps1', 'Run-Abdool.bat', 'README.md')
foreach ($file in $files) {
    $url = "$BaseUrl/$file"
    $dest = Join-Path $InstallDir $file
    Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
}

Write-Host 'Abdool downloaded successfully. Starting...' -ForegroundColor Green

$mainScript = Join-Path $InstallDir 'Abdool.ps1'
Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$mainScript`""
