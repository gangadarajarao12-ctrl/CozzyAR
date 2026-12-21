# Local build using 64-bit Windows and Zig 0.14.1.
param([string]$Zig='zig',[string]$Output=(Join-Path $PSScriptRoot 'cozzy\bin\win64'),[string]$Headers=(Join-Path $PSScriptRoot 'build'), [switch]$TestDriver)
$ErrorActionPreference = 'Stop'
$header = Join-Path $Headers 'openvr_driver.h'
$hash = '58B08C7E8E6836605C2BDB2B02459D43B6FE5D9DB0C8664AE78D697E8D17A17E'
if (!(Test-Path -LiteralPath $header)) {
    New-Item -ItemType Directory -Path $Headers -Force | Out-Null
    Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/ValveSoftware/openvr/89a78f2224fae83a99334ee87609be92daed17f1/headers/openvr_driver.h' -OutFile $header
}
if ((Get-FileHash -LiteralPath $header -Algorithm SHA256).Hash -ne $hash) { throw 'Unexpected OpenVR SDK header checksum.' }
New-Item -ItemType Directory -Path $Output -Force | Out-Null
& $Zig c++ -shared -O2 -s -fno-exceptions -fno-rtti "-I$Headers" (Join-Path $PSScriptRoot 'driver.cpp') -ld3d11 -o (Join-Path $Output 'driver_cozzy.dll')
if ($LASTEXITCODE) { throw 'Driver build failed.' }
Get-FileHash -LiteralPath (Join-Path $Output 'driver_cozzy.dll')

if ($TestDriver) {
    & $Zig c++ -shared -O2 -s -fno-exceptions -fno-rtti "-I$Headers" (Join-Path $PSScriptRoot 'Integration.cpp') -ld3d11 -o (Join-Path $Output 'integration.dll')
    if ($LASTEXITCODE) { throw 'Driver test build failed.' }
    & python (Join-Path $PSScriptRoot 'TestDriver.py') $Output
    if ($LASTEXITCODE) { throw 'Driver tests failed.' }
}
