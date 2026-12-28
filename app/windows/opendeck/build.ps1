# Makes out\pl.wnryba.satr.streamDeckPlugin, the plugin for OpenDeck, with the compiler that comes with Windows.
# The build of the app takes it from there.
$ErrorActionPreference = 'Stop'
$out = Join-Path $PSScriptRoot 'out'
$folder = Join-Path $out 'pl.wnryba.satr.sdPlugin'
if (Test-Path $folder) { Remove-Item -Recurse $folder }
New-Item -ItemType Directory -Force $folder | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'manifest.json') $folder

$compiler = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$program = Join-Path $folder 'satr-opendeck.exe'
& $compiler /nologo /optimize+ /warnaserror+ /codepage:65001 /target:winexe /r:System.Web.Extensions.dll /r:System.Drawing.dll "/out:$program" (Join-Path $PSScriptRoot 'Plugin.cs') (Join-Path $PSScriptRoot 'Pictures.cs')
if ($LASTEXITCODE) { throw 'The plugin for OpenDeck was not compiled' }
$icons = Start-Process $program '--icons', "`"$(Join-Path $folder 'icons')`"" -Wait -PassThru
if ($icons.ExitCode) { throw 'The icons were not drawn' }

# A zip with the folder inside. Names in it have "/", which older tools of PowerShell do not write.
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$package = Join-Path $out 'pl.wnryba.satr.streamDeckPlugin'
if (Test-Path $package) { Remove-Item $package }
$zip = [System.IO.Compression.ZipFile]::Open($package, 'Create')
try {
    foreach ($file in Get-ChildItem $folder -Recurse -File) {
        $name = $file.FullName.Substring($out.Length + 1).Replace('\', '/')
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $file.FullName, $name) | Out-Null
    }
} finally { $zip.Dispose() }
