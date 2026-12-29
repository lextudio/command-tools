#!/usr/bin/env pwsh
# Makes the platform folder artifacts/android: git and curl with git/build.ps1, then jq and ripgrep, for 64-bit ARM and Android 11 or later. For Linux and macOS.
# Needs the NDK in ANDROID_NDK_HOME; make, cmake, autoconf, automake, libtool and a C compiler for the machine itself; python3 with jinja2 and jsonschema, for
# Mbed TLS; and rustup, whose toolchain of the version in rust.ps1 has to be there with the target aarch64-linux-android.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../common.ps1" android
. "$PSScriptRoot/../rust.ps1"
. "$PSScriptRoot/tools.ps1"
$work = "$artifacts/work/android"
Reset-Folder "$artifacts/android"
Reset-Folder $work
Reset-Folder $programs
if ([IO.File]::Exists("$artifacts/components/android.json")) { [IO.File]::Delete("$artifacts/components/android.json") }
& "$PSScriptRoot/git/build.ps1"

"> jq $($sources.jq)"
$jq = "$work/jq"
Copy-Source 'jq' $jq
[IO.File]::WriteAllText("$jq/scripts/version", "#!/bin/sh`necho $($sources.jq)`n")  # It asks the repository around it.
Push-Location $jq
try {
    Invoke-Quietly autoreconf '-i'
    Invoke-Quietly ./configure '--host=aarch64-linux-android', '--disable-docs', '--with-oniguruma=builtin', '--enable-static', '--disable-shared',
        "CC=$compiler", "AR=$tools/llvm-ar", "RANLIB=$tools/llvm-ranlib", "CFLAGS=$options", "LDFLAGS=$link"
    Invoke-Quietly make "-j$jobs"
}
finally { Pop-Location }
Add-Program "$jq/jq" 'jq'
Add-License 'jq' $sources.jq 'MIT AND ICU AND dtoa AND BSD-2-Clause' (Get-SourceAddress 'jq') @{ 'COPYING' = "$jq/COPYING" }
Add-License 'Oniguruma' $sources.oniguruma 'BSD-2-Clause' (Get-SourceAddress 'jq/vendor/oniguruma') @{ 'COPYING' = "$jq/vendor/oniguruma/COPYING" }
Add-Component GIT 'https://github.com/jqlang/jq' "jq-$($sources.jq)" 'jq'
Add-Component GIT 'https://github.com/kkos/oniguruma' "v$($sources.oniguruma)" 'jq'

"> ripgrep $($sources.ripgrep)"
$ripgrep = "$work/ripgrep"
Copy-Source 'ripgrep' $ripgrep
$target = 'aarch64-linux-android'
$env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER = $compiler
$env:CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS = '-C link-arg=-Wl,-z,max-page-size=16384'
$env:GIT_CEILING_DIRECTORIES = $work  # Its version would name the commit of the repository around it.
Invoke-Program cargo "+$rustVersion", 'build', '--profile', 'release-lto', '--locked', '--target', $target, '--manifest-path', "$ripgrep/Cargo.toml", '--bin', 'rg'
Add-Program "$ripgrep/target/$target/release-lto/rg" 'rg'
Add-License 'ripgrep' $sources.ripgrep 'Unlicense OR MIT' (Get-SourceAddress 'ripgrep') @{ 'COPYING' = "$ripgrep/COPYING"; 'LICENSE-MIT' = "$ripgrep/LICENSE-MIT"; 'UNLICENSE' = "$ripgrep/UNLICENSE" }
$packages = @(Get-Packages $ripgrep 'ripgrep' $target)
foreach ($package in $packages) { Add-Component crates.io $package.name $package.version 'ripgrep' }
Add-RustLicenses $packages
Show-Files $programs
