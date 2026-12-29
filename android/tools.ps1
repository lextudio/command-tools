# For the build scripts of Android, after common.ps1 android: the compiler of the NDK, for 64-bit ARM and Android 11 or later.
if (-not $env:ANDROID_NDK_HOME) { throw 'ANDROID_NDK_HOME is not set.' }
$sources = Get-Content "$PSScriptRoot/sources.json" -Raw | ConvertFrom-Json
$jobs = [Math]::Max(2, [Environment]::ProcessorCount -shr 1)
$tools = [IO.Directory]::GetDirectories("$env:ANDROID_NDK_HOME/toolchains/llvm/prebuilt")[0] + '/bin'
$compiler = "$tools/aarch64-linux-android30-clang"
$options = '-Os -ffunction-sections -fdata-sections -fPIC'
$link = '-Wl,--gc-sections -Wl,-z,max-page-size=16384'  # Some devices have pages of 16 KB.
$programs = "$artifacts/android/lib/arm64-v8a"

<# Compiles and installs a project that has CMake files into the folder. #>
function Build-WithCMake([string]$source, [string]$folder, [string[]]$settings) {
    Invoke-Quietly cmake (@('-S', $source, '-B', "$source-build", "-DCMAKE_TOOLCHAIN_FILE=$env:ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake",
        '-DANDROID_ABI=arm64-v8a', '-DANDROID_PLATFORM=android-30', '-DCMAKE_BUILD_TYPE=MinSizeRel', "-DCMAKE_C_FLAGS=$options", "-DCMAKE_EXE_LINKER_FLAGS=$link",
        "-DCMAKE_INSTALL_PREFIX=$folder", '-DCMAKE_INSTALL_LIBDIR=lib') + $settings)
    Invoke-Quietly cmake '--build', "$source-build", '-j', $jobs, '--target', 'install'
}

<# Puts a program among the platform's files. Android installs only files with names such as lib*.so. #>
function Add-Program([string]$file, [string]$name) {
    Invoke-Quietly "$tools/llvm-strip" '-o', "$programs/lib$name.so", $file
    $header = (& "$tools/llvm-readelf" --file-header --program-headers "$programs/lib$name.so") -join "`n"
    if ($LASTEXITCODE -ne 0 -or $header -cnotmatch 'AArch64' -or $header -cnotmatch '/system/bin/linker64') { throw "$name is not a program for Android on 64-bit ARM." }
    foreach ($segment in [regex]::Matches($header, '(?m)^\s*LOAD\s.*\s(0x[0-9a-f]+)$')) {
        if ([Convert]::ToInt64($segment.Groups[1].Value, 16) -lt 16384) { throw "$name does not start on a device with pages of 16 KB." }
    }
}
