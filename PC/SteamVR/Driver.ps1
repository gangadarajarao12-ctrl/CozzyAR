# Explicit, optional driver registration. Run only with SteamVR closed.
param([ValidateSet('Check','Add','Remove')][string]$Action='Check',[string]$Runtime='')
$ErrorActionPreference = 'Stop'
if (!$Runtime) {
    $config=Join-Path $env:LOCALAPPDATA 'openvr\openvrpaths.vrpath'
    if (Test-Path -LiteralPath $config) {
        $Runtime=@((Get-Content -LiteralPath $config -Raw | ConvertFrom-Json).runtime)[0]
    }
    if (!$Runtime) { $Runtime=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Steam\steamapps\common\SteamVR' }
}
$tool=Join-Path $Runtime 'bin\win64\vrpathreg.exe'
$dir=Join-Path $PSScriptRoot 'cozzy'
$dll=Join-Path $dir 'bin\win64\driver_cozzy.dll'
if (!(Test-Path -LiteralPath $tool -PathType Leaf)) {
    Write-Host 'SteamVR was not found here. Use -Runtime with your existing SteamVR folder.'
    return
}
if ($Action -eq 'Check') {
    Write-Host "Driver present = $(Test-Path -LiteralPath $dll)"
    & $tool show
    return
}
if (Get-Process -Name vrserver,vrcompositor -ErrorAction SilentlyContinue) { throw 'Close SteamVR first.' }
if ($Action -eq 'Add') {
    if (!(Test-Path -LiteralPath $dll)) { throw 'Extract the PC package first or run Build.ps1.' }
    & $tool adddriver $dir
} else { & $tool removedriver $dir }
if ($LASTEXITCODE) { throw 'The SteamVR registration command failed.' }
& $tool show
