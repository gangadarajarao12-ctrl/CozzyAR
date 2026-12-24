# Launch manually on a trusted home network. This script never adds a firewall rule.
param([ValidateRange(1,64)][int]$Monitor=1,[ValidateRange(55,75)][int]$GameIPD=63,[switch]$Easy)
$ErrorActionPreference = "Stop"
$venv = Join-Path $PSScriptRoot '.venv'
$python = Join-Path $venv 'Scripts\python.exe'
if (-not (Test-Path -LiteralPath $python)) {
    Write-Host 'Preparing a private Python environment for Cozzy AR...'
    python -m venv $venv
    if ($LASTEXITCODE) { throw 'Python 3.12 or newer is required.' }
}
& $python -m pip install --disable-pip-version-check -r (Join-Path $PSScriptRoot 'requirements.txt')
if ($LASTEXITCODE) { throw 'Dependency setup failed.' }
$hostsFound = @(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } | ForEach-Object { $_.IPv4Address.IPAddress } | Where-Object { $_ -match '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' })
if ($hostsFound.Count -eq 1) { $choice = $hostsFound[0] }
else {
    Write-Host "Private network addresses: $($hostsFound -join ', ')"
    $choice = Read-Host "PC address on your phone's Wi-Fi network"
}
& $python (Join-Path $PSScriptRoot 'companion.py') --bind $choice --monitor $Monitor --game-ipd $GameIPD $(if ($Easy) { '--easy' })
