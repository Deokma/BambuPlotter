# Experimental native Windows x64 build. No printer is contacted by this script.
[CmdletBinding()]
param(
    [ValidateRange(1, 64)][int]$Jobs = 2,
    [switch]$SkipDependencies,
    [switch]$DependenciesOnly
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($SkipDependencies -and $DependenciesOnly) { throw 'Conflicting dependency options.' }

function Invoke-Native {
    param([string]$Command, [string[]]$Arguments)
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Command exited with code $LASTEXITCODE" }
}

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (!(Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio Installer / vswhere not found.' }
$vs = @(& $vswhere -latest -products '*' -version '[17.0,19.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -format json | ConvertFrom-Json)
if ($LASTEXITCODE -ne 0 -or $vs.Count -eq 0) { throw 'Install VS 2022 or 2026 with Desktop development with C++.' }
$major = ([version]$vs[0].installationVersion).Major
$generator = switch ($major) { 17 { 'Visual Studio 17 2022' }; 18 { 'Visual Studio 18 2026' }; default { throw 'Unsupported Visual Studio version.' } }
# Explicit CI selection avoids unrelated tools shadowing CMake on PATH.
$cmake = if ($env:PLOTTER_CMAKE) {
    (Resolve-Path -LiteralPath $env:PLOTTER_CMAKE).Path
} else {
    (Get-Command cmake.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
}
# OpenSSL and Boost invoke native build tools outside CMake's compiler setup.
$devShellModule = Join-Path $vs[0].installationPath 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll'
if (!(Test-Path -LiteralPath $devShellModule -PathType Leaf)) { throw 'Visual Studio Developer Shell module missing.' }
Import-Module $devShellModule
Enter-VsDevShell -VsInstallPath $vs[0].installationPath -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
$env:PATH = "$(Split-Path $cmake);$env:PATH"
foreach ($tool in @('cl.exe', 'nmake.exe', 'msbuild.exe')) {
    $nativeTool = Get-Command $tool -CommandType Application -ErrorAction Stop | Select-Object -First 1
    Write-Host "$tool : $($nativeTool.Source)"
}
Write-Host "Using CMake: $cmake"
$ctest = Join-Path (Split-Path $cmake) 'ctest.exe'
$cmakeVersionText = & $cmake --version | Select-Object -First 1
if ($cmakeVersionText -notmatch '([0-9]+\.[0-9]+\.[0-9]+)') { throw 'Cannot determine CMake version.' }
$cmakeVersion = [version]$Matches[1]
Write-Host "CMake $cmakeVersion, generator $generator"
if ($cmakeVersion -lt [version]'3.31.0' -or $cmakeVersion -ge [version]'5.0.0') { throw 'Use CMake 3.31 to 4.x.' }
if ($major -eq 18 -and $cmakeVersion -lt [version]'4.2.0') { throw 'Visual Studio 2026 requires CMake 4.2 or later.' }
$common = @('-G', $generator, '-A', 'x64', "-DCMAKE_GENERATOR_INSTANCE=$($vs[0].installationPath)")
$depsBuild = Join-Path $root 'deps/build/plotter-windows-x64'
$depsInstall = Join-Path $depsBuild 'BambuStudio_dep'
$prefix = Join-Path $depsInstall 'usr/local'
$appBuild = Join-Path $root 'build/plotter-windows-x64'
$stage = Join-Path $appBuild ('package-' + [guid]::NewGuid().ToString('N'))
$dist = Join-Path $root 'dist'

Push-Location $root
try {
    if (!$SkipDependencies) {
        Invoke-Native $cmake (@('-S', (Join-Path $root 'deps'), '-B', $depsBuild) + $common + @("-DDESTDIR=$depsInstall", '-DCMAKE_BUILD_TYPE=Release', '-DDEP_DEBUG=OFF'))
        Invoke-Native $cmake @('--build', $depsBuild, '--config', 'Release', '--parallel', "$Jobs")
    }
    if (!(Test-Path -LiteralPath $prefix -PathType Container)) { throw "Dependency prefix missing: $prefix" }
    if ($DependenciesOnly) { return }
    $env:PATH = "$(Join-Path $prefix 'bin');$(Join-Path $prefix 'lib');$env:PATH"
    $pkgConfigArgs = @()
    if ($env:PKG_CONFIG) {
        $pkgConfig = (Resolve-Path -LiteralPath $env:PKG_CONFIG).Path
        Invoke-Native $pkgConfig @('--version')
        $pkgConfigArgs += "-DPKG_CONFIG_EXECUTABLE:FILEPATH=$pkgConfig"
    }
    Invoke-Native $cmake (@('-S', $root, '-B', $appBuild) + $common + $pkgConfigArgs + @(
        "-DCMAKE_PREFIX_PATH=$prefix", "-DCMAKE_INSTALL_PREFIX=$stage", '-DCMAKE_BUILD_TYPE=Release',
        '-DBBL_RELEASE_TO_PUBLIC=1', '-DBBL_INTERNAL_TESTING=0', '-DSLIC3R_BUILD_TESTS=ON'
    ))
    Invoke-Native $cmake @('--build', $appBuild, '--config', 'Release', '--target', 'install', '--parallel', "$Jobs")
    $env:PATH = "$stage;$(Join-Path $appBuild 'src/Release');$env:PATH"
    Invoke-Native $cmake @('--build', $appBuild, '--config', 'Release', '--target', 'plotter_tests', '--parallel', "$Jobs")
    Invoke-Native $ctest @('--test-dir', $appBuild, '-C', 'Release', '-R', '^plotter_tests$', '--output-on-failure', '--no-tests=error')
    foreach ($entry in @('bambu-studio.exe', 'BambuStudio.dll', 'resources')) {
        if (!(Test-Path -LiteralPath (Join-Path $stage $entry))) { throw "Incomplete install: $entry missing." }
    }
    foreach ($entry in @('LICENSE', 'README.md', 'doc/plotter-windows.md')) {
        Copy-Item -LiteralPath (Join-Path $root $entry) -Destination $stage
    }
    @'
Experimental Windows build. Not hardware-validated.
Launch bambu-studio.exe. Its original name is retained for the Windows DLL loader.
Source: https://github.com/Deokma/BambuPlotter (AGPL-3.0).
Networking plugin not bundled; see plotter-windows.md.
Do not send jobs until calibration and a supervised cold dry run have been verified.
'@ | Set-Content -LiteralPath (Join-Path $stage 'WINDOWS-EXPERIMENTAL.txt') -Encoding utf8
    New-Item -ItemType Directory -Path $dist -Force | Out-Null
    $zip = Join-Path $dist 'BambuPlotter-windows-x64-experimental.zip'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $tempZip = "$zip.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [System.IO.Compression.ZipFile]::CreateFromDirectory($stage, $tempZip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
        Move-Item -LiteralPath $tempZip -Destination $zip -Force
    } finally {
        if (Test-Path -LiteralPath $tempZip) { Remove-Item -LiteralPath $tempZip -Force }
    }
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $([IO.Path]::GetFileName($zip))" | Set-Content -LiteralPath "$zip.sha256" -Encoding ascii
    Write-Host "Archive: $zip"
} finally {
    Pop-Location
}
