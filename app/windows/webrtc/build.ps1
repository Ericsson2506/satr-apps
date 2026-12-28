# Builds libwebrtc.dll and tests its encoder. The result is where the CMakeLists.txt of the app looks for it.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$folder = $PSScriptRoot
$work = if ($env:RUNNER_TEMP) { "$env:RUNNER_TEMP\webrtc" } else { "$env:TEMP\satr-webrtc" }
New-Item -ItemType Directory -Force $work | Out-Null

# Both parts come from the branch m150_release of webrtc-sdk/webrtc, like the library in flutter_webrtc 1.8.0.
$archive = "$work\webrtc.zip"
if (!(Test-Path $archive)) {
    Invoke-WebRequest 'https://github.com/livekit/rust-sdks/releases/download/webrtc-a6e4448/webrtc-win-x64-release.zip' -OutFile $archive
}
if ((Get-FileHash $archive).Hash -ne '464C2AFF2FF84F78E08C205A21CFF82EF093A2532CF0BD800BB34347A0F0360C') { throw 'The downloaded WebRTC is not the expected one' }
if (!(Test-Path "$work\win-x64-release")) { tar -xf $archive -C $work; if ($LASTEXITCODE) { throw 'WebRTC was not unpacked' } }

$wrapper = "$work\libwebrtc"
if (!(Test-Path $wrapper)) {
    git init --quiet $wrapper
    git -C $wrapper fetch --quiet --depth 1 https://github.com/webrtc-sdk/libwebrtc 584149477d9c9232fc4ea47229d88a69e8201d10
    if ($LASTEXITCODE) { throw 'The wrapper was not downloaded' }
    git -C $wrapper checkout --quiet FETCH_HEAD
    git -C $wrapper apply --ignore-whitespace "$folder\wrapper.patch"
    if ($LASTEXITCODE) { throw 'The wrapper was not changed' }
}

$studio = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property installationPath
$commands = @(
    "call `"$studio\VC\Auxiliary\Build\vcvars64.bat`"",
    "cmake -S `"$folder`" -B `"$work\build`" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=clang-cl -DWEBRTC=`"$($work -replace '\\', '/')/win-x64-release`" -DWRAPPER=`"$($wrapper -replace '\\', '/')`"",
    "cmake --build `"$work\build`" -- -k 12"
)
cmd /c ($commands -join ' && ')
if ($LASTEXITCODE) { throw 'The library was not built' }

& "$work\build\encoder_test.exe"
if ($LASTEXITCODE) { throw 'The encoder does not work' }

New-Item -ItemType Directory -Force "$folder\out" | Out-Null
Copy-Item "$work\build\libwebrtc.dll", "$work\win-x64-release\LICENSE.md" "$folder\out"
Get-Item "$folder\out\*" | Format-Table Name, Length
