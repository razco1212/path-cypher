# Packs the release build into one installer:  CypherPlanner-Setup.exe
# Run "flutter build windows --release" first, then this script.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$release = Join-Path $root 'build\windows\x64\runner\Release'
if (-not (Test-Path (Join-Path $release 'CypherPlanner.exe'))) { throw 'Build the release app first.' }

$out = Join-Path $root 'build\installer'
$stage = Join-Path $out 'app'
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item (Join-Path $release '*') $stage -Recurse
Copy-Item (Join-Path $root 'LICENSE') (Join-Path $stage 'LICENSE.txt')
# Microsoft's C++ runtime, so the app also opens on computers that don't have it
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    Copy-Item (Join-Path $env:WINDIR "System32\$dll") $stage
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = Join-Path $out 'app.zip'
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip)

$setup = Join-Path $out 'CypherPlanner-Setup.exe'
& "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 /optimize `
    "/out:$setup" "/win32icon:$root\windows\icon.ico" "/win32manifest:$PSScriptRoot\app.manifest" `
    "/resource:$zip,app.zip" "/resource:$root\images\icon.png,logo.png" `
    /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll `
    "$PSScriptRoot\Setup.cs"
if ($LASTEXITCODE -ne 0) { throw 'The installer did not compile.' }
Write-Host "Made $setup"
