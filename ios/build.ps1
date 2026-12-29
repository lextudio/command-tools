#!/usr/bin/env pwsh
# Makes the git of the iPad version: libgit2 (externals/libgit2, unchanged, without its deps/xdiff), ios/diff with libdiff of externals/got in its place,
# and the program in ios/git.
#
#   build.ps1 <part>    # into artifacts/ios
#
# library       lib/LeXtudio.EmbeddedGit.dll, through which an application calls it, and the licenses (DOTNET is the program, if it is not `dotnet`)
# ios-arm64     native/libembedded-git.a, with Xcode
# The same for the tests on a desktop, in tests/<part>:
# osx-arm64     with Xcode
# linux-*       with clang, or the compiler CC, on a machine of that kind
# win-*         with llvm-mingw, whose folder is LLVM_MINGW
param([Parameter(Mandatory)][ValidateSet('library', 'ios-arm64', 'osx-arm64', 'linux-x64', 'linux-arm64', 'win-x64', 'win-arm64')][string]$Part)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../common.ps1" ios
$source = "$externals/libgit2"
$own = "$PSScriptRoot/git"
$diff = "$PSScriptRoot/diff"
if (-not [IO.File]::Exists("$source/COPYING")) { throw 'externals/libgit2 is empty: git submodule update --init externals/libgit2' }

if ($Part -ceq 'library') {
    $output = "$artifacts/ios/lib"
    Reset-Folder $output
    & ($env:DOTNET ? $env:DOTNET : 'dotnet') build "$PSScriptRoot/LeXtudio.EmbeddedGit" -c Release --nologo '-v:q' "-p:PublicFolder=$output/"
    if ($LASTEXITCODE -ne 0) { throw 'The library was not built.' }
    $defines = @{ 'include/git2/version.h' = 'LIBGIT2_VERSION'; 'deps/zlib/zlib.h' = 'ZLIB_VERSION' }
    $versions = @{}
    foreach ($file in $defines.Keys) {
        if ([IO.File]::ReadAllText("$source/$file") -cnotmatch "#define $($defines[$file])\s+`"([\d.]+)`"") { throw "$file does not tell its version." }
        $versions[$defines[$file]] = $Matches[1]
    }
    $pcre = [IO.File]::ReadAllText("$source/deps/pcre2/pcre2.h")
    $http = [IO.File]::ReadAllText("$source/deps/llhttp/llhttp.h")
    if ($pcre -cnotmatch '(?s)#define PCRE2_MAJOR\s+(\d+).*?#define PCRE2_MINOR\s+(\d+)') { throw 'PCRE2 does not tell its version.' }
    $versions['PCRE2'] = "$($Matches[1]).$($Matches[2])"
    if ($http -cnotmatch '(?s)#define LLHTTP_VERSION_MAJOR (\d+).*?_MINOR (\d+).*?_PATCH (\d+)') { throw 'llhttp does not tell its version.' }
    $versions['llhttp'] = "$($Matches[1]).$($Matches[2]).$($Matches[3])"
    $texts = @{ 'COPYING' = "$source/COPYING" }  # It has the texts of what libgit2 brings with it, too.
    $address = Get-SourceAddress 'libgit2'
    Add-License 'libgit2' $versions['LIBGIT2_VERSION'] 'GPL-2.0-only WITH GCC-exception-2.0' $address $texts
    # The last release before the commit, for which the known vulnerabilities are looked up.
    if ([IO.File]::ReadAllText("$externals/got/CHANGES") -cnotmatch '^\* got ([\d.]+);') { throw 'externals/got does not tell its version.' }
    $gotVersion = $Matches[1]
    Add-License 'libdiff' "$gotVersion of Game of Trees, with later changes" 'ISC' (Get-SourceAddress 'got') @{ 'LICENSE' = "$diff/libdiff/LICENSE" }
    Add-Component GIT 'https://github.com/libgit2/libgit2' "v$($versions['LIBGIT2_VERSION'])" 'embedded-git'
    Add-Component GIT 'https://github.com/madler/zlib' "v$($versions['ZLIB_VERSION'])" 'embedded-git'
    Add-Component GIT 'https://github.com/PCRE2Project/pcre2' "pcre2-$($versions['PCRE2'])" 'embedded-git'
    Add-Component GIT 'https://github.com/nodejs/llhttp' "v$($versions['llhttp'])" 'embedded-git'
    Add-Component GIT 'https://github.com/gameoftrees/got' $gotVersion 'embedded-git'
    Show-Files $output
    return
}

$objects = "$artifacts/objects/ios/$Part"
$output = $Part -ceq 'ios-arm64' ? "$artifacts/ios/native" : "$artifacts/ios/tests/$Part"

function Get-Text([string]$program, [string[]]$arguments) {
    $text = & $program @arguments
    if ($LASTEXITCODE -ne 0) { throw "Failed: $program $arguments" }
    return "$text".Trim()
}

# How to compile, and how to link all objects. Only embedded_git_run is visible: an application may have a zlib of its own.
$system, $architecture = $Part.Split('-')
$options = @('-Os', '-ffunction-sections', '-fdata-sections', '-fvisibility=hidden')
$library = 'libembedded-git.so'
$link = @('-shared', '-Wl,--gc-sections', "-Wl,--version-script=$own/exports.map", '-Wl,-z,max-page-size=16384', '-Wl,-soname,libembedded-git.so', '-Wl,-s')
switch ($system) {
    'ios' {
        $compiler = Get-Text xcrun '--sdk', 'iphoneos', '--find', 'clang'
        $options += '-target', 'arm64-apple-ios15.0', '-isysroot', (Get-Text xcrun '--sdk', 'iphoneos', '--show-sdk-path')
        $library = 'libembedded-git.a'
    }
    'osx' {
        $compiler = Get-Text xcrun '--find', 'clang'
        $options += '-target', 'arm64-apple-macos13.0', '-isysroot', (Get-Text xcrun '--show-sdk-path')
        $library = 'libembedded-git.dylib'
        $link = @('-dynamiclib', '-Wl,-dead_strip', '-Wl,-x', '-Wl,-exported_symbol,_embedded_git_run', '-install_name', '@rpath/libembedded-git.dylib')
    }
    'linux' {
        $compiler = $env:CC ? $env:CC : 'clang'
        $options += '-fPIC'
    }
    'win' {
        if (-not $env:LLVM_MINGW) { throw 'LLVM_MINGW is not set' }
        $compiler = "$env:LLVM_MINGW/bin/clang" + ($IsWindows ? '.exe' : '')
        $options += '-target', (($architecture -ceq 'x64' ? 'x86_64' : 'aarch64') + '-w64-mingw32'), '-DWIN32', '-D_WIN32_WINNT=0x0A00', '-D__USE_MINGW_ANSI_STDIO=1', '-D_POSIX_THREAD_SAFE_FUNCTIONS'
        $library = 'embedded-git.dll'
        $link = @('-shared', '-Wl,--gc-sections', '-Wl,-s', '-static', '-lws2_32', '-lsecur32', '-ladvapi32', '-lole32', '-lrpcrt4', '-lcrypt32', '-lwinpthread')
    }
}
$options += '-D_GNU_SOURCE', '-Wno-incompatible-pointer-types', '-DPCRE2_STATIC', '-DPCRE2_EXPORT=', '-DPCRE2_EXP_DECL=extern', '-DPCRE2_EXP_DEFN='
# libgit2 has a process.h of its own, which the system's headers must not get for <process.h>.
$includes = @("-I$own", "-I$source/include", '-iquote', "$source/src/util", '-iquote', "$source/src/libgit2") + @('pcre2', 'zlib', 'llhttp').ForEach({ "-I$source/deps/$_" }) + "-I$diff"
$systemFiles = $system -ceq 'win' ? 'win32' : 'unix'
$got = "$objects/got"
# The switches are those of libgit2's CMake files.
$groups = @(
    @{ Files = "$source/src/libgit2/*.c", "$source/src/libgit2/streams/*.c", "$source/src/libgit2/transports/*.c", "$source/src/util/*.c", "$source/src/util/allocators/*.c", "$source/src/util/$systemFiles/*.c"
       Options = '-DPCRE2_CODE_UNIT_WIDTH=8' }
    @{ Files = "$source/src/util/hash/builtin.c", "$source/src/util/hash/collisiondetect.c", "$source/src/util/hash/rfc6234/*.c", "$source/src/util/hash/sha1dc/*.c"
       Options = '-DSHA1DC_NO_STANDARD_INCLUDES=1', '-DSHA1DC_CUSTOM_INCLUDE_SHA1_C="git2_util.h"', '-DSHA1DC_CUSTOM_INCLUDE_UBC_CHECK_C="git2_util.h"' }
    @{ Files = "$source/deps/llhttp/*.c"; Options = @() }
    @{ Files = @('main', 'myers', 'patience').ForEach({ "$got/lib/diff_$_.c" }); Options = "-I$diff/libdiff", '-idirafter', "$got/lib", '-include', "$diff/libdiff/compat.h" }
    @{ Files = "$diff/*.c"; Options = '-idirafter', "$got/lib", '-Wall', '-Werror'; IsOwn = $true }
    @{ Files = "$source/deps/zlib/*.c"; Options = @('-DNO_VIZ', '-DSTDC', '-DNO_GZIP') + ($system -ceq 'win' ? @() : @('-DHAVE_SYS_TYPES_H', '-DHAVE_STDINT_H', '-DHAVE_STDDEF_H', '-DHAVE_UNISTD_H')) }
    @{ Files = "$source/deps/pcre2/*.c"
       Options = '-DPCRE2_CODE_UNIT_WIDTH=8', '-DSUPPORT_PCRE2_8', '-DSUPPORT_UNICODE', '-DNEWLINE_DEFAULT=2', '-DLINK_SIZE=2', '-DMAX_VARLOOKBEHIND=255', '-DPARENS_NEST_LIMIT=250',
           '-DHEAP_LIMIT=20000000', '-DMATCH_LIMIT=10000000', '-DMATCH_LIMIT_DEPTH=MATCH_LIMIT', '-DMAX_NAME_SIZE=128', '-DMAX_NAME_COUNT=10000' }
    @{ Files = "$own/*.c"; Options = '-Wall', '-Werror', '-Wincompatible-pointer-types'; IsOwn = $true }
)
Reset-Folder $objects
Reset-Folder $output
Copy-Source 'got' $got
$work = foreach ($group in $groups) {
    foreach ($file in (Get-ChildItem $group.Files).Where({ $_.Name -cne 'pcre2_fuzzsupport.c' })) {
        @{ File = $file.FullName; Options = $group.IsOwn ? $group.Options : @($group.Options) + '-w'
           Object = "$objects/" + [IO.Path]::GetRelativePath("$PSScriptRoot/..", $file.FullName).Replace('\', '/').Replace('/', '-') + '.o' }
    }
}
"> $($work.Count) files for $Part"
$failed = @($work | ForEach-Object -ThrottleLimit ([Math]::Max(2, [Environment]::ProcessorCount / 2)) -Parallel {
    $options, $includes = $using:options, $using:includes
    $says = & $using:compiler -c $_.File -o $_.Object @options @($_.Options) @includes 2>&1
    if ($LASTEXITCODE -ne 0) { "$($_.File)`n$($says -join "`n")" }
})
if ($failed) {
    $failed | Out-Host
    throw "$($failed.Count) files did not compile"
}

$list = "$objects/objects.txt"
[IO.File]::WriteAllLines($list, [string[]]$work.ForEach({ '"' + $_.Object.Replace('\', '/') + '"' }))
if ($system -ceq 'ios') {
    # One object in which everything else is private, and an archive of it.
    & $compiler @options -nostdlib -r "@$list" '-Wl,-exported_symbol,_embedded_git_run' -o "$objects/all.o"
    if ($LASTEXITCODE -eq 0) { & xcrun libtool -static -o "$output/$library" "$objects/all.o" }
}
else { & $compiler @options "@$list" -o "$output/$library" @link }
if ($LASTEXITCODE -ne 0) { throw 'git was not linked.' }
Show-Files $output
