#!/usr/bin/env pwsh
# Compiles git for Android on 64-bit ARM into artifacts/native, from the releases in sources.json and the changes in patches/.
# Runs on Linux and macOS and needs the NDK in ANDROID_NDK_HOME, make, cmake and a C compiler for the machine itself.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

if (-not $env:ANDROID_NDK_HOME) { throw 'ANDROID_NDK_HOME is not set' }
$tools = [IO.Directory]::GetDirectories("$env:ANDROID_NDK_HOME/toolchains/llvm/prebuilt")[0] + '/bin'
$compiler = "$tools/aarch64-linux-android30-clang"
$artifacts = "$PSScriptRoot/artifacts"
$libraries = "$artifacts/libraries"
$output = "$artifacts/native"
$jobs = [Math]::Max(2, [Environment]::ProcessorCount / 2)
$options = '-Os -ffunction-sections -fdata-sections -fPIC'

function Reset-Folder([string]$folder) {
    if ([IO.Directory]::Exists($folder)) { [IO.Directory]::Delete($folder, $true) }
    [void][IO.Directory]::CreateDirectory($folder)
}

<# Runs a program in the current folder. What it says is shown only when it fails. #>
function Invoke-Quietly([string]$program, [string[]]$arguments) {
    $PSNativeCommandUseErrorActionPreference = $false
    $said = & $program @arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $said | Select-Object -Last 60 | Out-Host
        throw "Failed: $program $($arguments[0])"
    }
}

$sources = Get-Content "$PSScriptRoot/sources.json" -Raw | ConvertFrom-Json -AsHashtable
[void][IO.Directory]::CreateDirectory("$artifacts/downloads")
Reset-Folder "$artifacts/sources"
$folders = @{}
foreach ($name in $sources.Keys) {
    $source = $sources[$name]
    $file = "$artifacts/downloads/" + $source.address.Split('/')[-1]
    if (-not [IO.File]::Exists($file)) {
        "> $($source.address)"
        Invoke-WebRequest $source.address -OutFile "$file.part"
        [IO.File]::Move("$file.part", $file)
    }
    if ((Get-FileHash $file -Algorithm SHA256).Hash -ine $source.sha256) { throw "$file is not the file of sources.json" }
    tar -xf $file -C "$artifacts/sources"
    $folders[$name] = "$artifacts/sources/$name-$($source.version)"
}
foreach ($patch in [IO.Directory]::GetFiles("$PSScriptRoot/patches", 'git-*.patch')) { Invoke-Quietly patch '-d', $folders.git, '-p1', '-i', $patch }
Reset-Folder $libraries
Reset-Folder $output

"> Mbed TLS $($sources.mbedtls.version)"
Invoke-Quietly cmake '-S', $folders.mbedtls, '-B', "$artifacts/sources/mbedtls-build", "-DCMAKE_TOOLCHAIN_FILE=$env:ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake",
    '-DANDROID_ABI=arm64-v8a', '-DANDROID_PLATFORM=android-30', '-DCMAKE_BUILD_TYPE=MinSizeRel', "-DCMAKE_C_FLAGS=$options", "-DCMAKE_INSTALL_PREFIX=$libraries",
    '-DCMAKE_INSTALL_LIBDIR=lib', '-DENABLE_PROGRAMS=OFF', '-DENABLE_TESTING=OFF', '-DMBEDTLS_FATAL_WARNINGS=OFF', '-DTF_PSA_CRYPTO_FATAL_WARNINGS=OFF'
Invoke-Quietly cmake '--build', "$artifacts/sources/mbedtls-build", '-j', $jobs, '--target', 'install'

"> curl $($sources.curl.version)"
Push-Location $folders.curl
try {
    $without = 'libpsl', 'brotli', 'zstd', 'nghttp2', 'libidn2', 'ca-bundle', 'ca-path'
    $disabled = 'shared', 'ldap', 'ldaps', 'rtsp', 'dict', 'telnet', 'tftp', 'pop3', 'imap', 'smb', 'smtp', 'gopher', 'mqtt', 'ftp', 'file', 'ipfs', 'manual', 'docs', 'unix-sockets'
    Invoke-Quietly ./configure (@('--host=aarch64-linux-android', "--prefix=$libraries", '--enable-static', "--with-mbedtls=$libraries", '--with-zlib') +
        $without.ForEach({ "--without-$_" }) + $disabled.ForEach({ "--disable-$_" }) +
        @("CC=$compiler", "AR=$tools/llvm-ar", "RANLIB=$tools/llvm-ranlib", "CFLAGS=$options"))
    Invoke-Quietly make "-j$jobs"
    Invoke-Quietly make 'install'
}
finally { Pop-Location }

"> git $($sources.git.version)"
$programs = 'git', 'git-remote-http', 'git-sh-i18n--envsubst'
$scripts = 'git-merge-octopus', 'git-merge-one-file', 'git-merge-resolve', 'git-sh-i18n', 'git-sh-setup', 'git-submodule'
# Its own SHA-1 finds collisions. SHELL_PATH_CQ_SQ is the shell that git starts; the machine's shell runs the scripts of the build.
Invoke-Quietly make (@('-C', $folders.git, "-j$jobs", 'uname_S=Linux', 'uname_M=aarch64', 'uname_O=Android', "CC=$compiler", "AR=$tools/llvm-ar", 'HOST_CC=cc',
    "CFLAGS=$options -I$libraries/include", "LDFLAGS=-L$libraries/lib -Wl,--gc-sections -Wl,-z,max-page-size=16384 -pie", 'SHELL_PATH_CQ_SQ="/system/bin/sh"',
    'NO_RUST=1', 'NO_OPENSSL=1', 'NO_GETTEXT=1', 'NO_EXPAT=1', 'NO_PERL=1', 'NO_PYTHON=1', 'NO_TCLTK=1', 'NO_ICONV=1', 'NO_GECOS_IN_PWENT=1', 'NO_REGEX=NeedsStartEnd',
    'CSPRNG_METHOD=arc4random', 'HAVE_SYNC_FILE_RANGE=', 'HAVE_LIBCHARSET_H=', 'NEEDS_LIBRT=', 'PTHREAD_LIBS=', 'DEFAULT_PAGER=cat', 'DEFAULT_EDITOR=:',
    "CURL_CONFIG=$libraries/bin/curl-config", 'CURL_CFLAGS=-DCURL_STATICLIB', 'CURL_LDFLAGS=-lcurl -lmbedtls -lmbedx509 -lmbedcrypto -lz') + $programs + $scripts)

# Android installs only files with such names.
foreach ($program in $programs) { & "$tools/llvm-strip" -o "$output/lib$program.so" "$($folders.git)/$program" }
[void][IO.Directory]::CreateDirectory("$output/git-core")
foreach ($script in $scripts) {
    $text = [IO.File]::ReadAllText("$($folders.git)/$script")
    [IO.File]::WriteAllText("$output/git-core/$script", ($text -creplace '\A#!/bin/sh', '#!/system/bin/sh'))
}
[void][IO.Directory]::CreateDirectory("$output/licenses")
[IO.File]::Copy("$($folders.git)/COPYING", "$output/licenses/git.txt")
[IO.File]::Copy("$($folders.curl)/COPYING", "$output/licenses/curl.txt")
[IO.File]::Copy("$($folders.mbedtls)/LICENSE", "$output/licenses/mbedtls.txt")
foreach ($file in [IO.Directory]::GetFiles($output)) { '{0}: {1:0} KB' -f [IO.Path]::GetFileName($file), ([IO.FileInfo]::new($file).Length / 1KB) }
