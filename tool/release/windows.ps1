# Packs the Windows build into dist/: an installer, and a zip that needs none.
# With an APK as the first argument, KarlShare can give itself to Android phones.
param([string]$Apk = '')
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '../..')
$bundle = 'build/windows/x64/runner/Release'
$version = (Select-String -Path pubspec.yaml -Pattern '^version: ([\d.]+)').Matches[0].Groups[1].Value

# Not every Windows has the C++ runtime.
$where = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $where -latest -products * -property installationPath
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory | Select-Object -Last 1
foreach ($f in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') { Copy-Item "$crt\$f" $bundle }
if ($Apk) { Copy-Item $Apk "$bundle/data/KarlShare.apk" }

New-Item -ItemType Directory -Force dist | Out-Null
& "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" /Qp "/DVersion=$version" tool/release/windows.iss
if ($LASTEXITCODE) { throw 'The installer was not made.' }
$folder = "$env:TEMP/ks/KarlShare"
New-Item -ItemType Directory -Force $folder | Out-Null
Copy-Item "$bundle/*" $folder -Recurse -Force
Compress-Archive $folder dist/karlshare-windows.zip -Force
Get-ChildItem dist
