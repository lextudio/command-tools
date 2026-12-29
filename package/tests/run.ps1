#!/usr/bin/env pwsh
# Tests pack.ps1 and the .targets file with small files in place of the programs. DOTNET is the program, if it is not `dotnet`.
$ErrorActionPreference = 'Stop'
$pack = "$PSScriptRoot/../pack.ps1"
$dotnet = $env:DOTNET ? $env:DOTNET : 'dotnet'
$root = [IO.Path]::Combine([IO.Path]::GetTempPath(), "command-tools-$([Guid]::NewGuid())")
$failed = 0

function Write-File([string]$path, [string]$text = 'x') {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$root/$path"))
    [IO.File]::WriteAllText("$root/$path", $text)
}
function Write-Licenses([string]$platform, [string]$name, [string]$license) {
    Write-File "$platform/THIRD-PARTY-NOTICES/$name/COPYING"
    Write-File "$platform/licenses.json" (ConvertTo-Json @(@{ name = $name; version = '1'; license = $license; source = 'https://example.com'; texts = @("THIRD-PARTY-NOTICES/$name/COPYING") }) -Depth 4)
}
function Reset-Files {
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root, $true) }
    foreach ($file in 'client.js', 'worker.js', 'commands.js', 'wasi.js', 'memory-files.js', 'changes.js', 'commands.json', 'git/git.js', 'git/program.js', 'git/program.wasm',
        'coreutils.wasm', 'grep.wasm', 'find.wasm', 'sed.wasm', 'diffutils.wasm') { Write-File "browser/$file" }
    Write-Licenses browser git 'GPL-2.0-only'
    Write-File 'ios/lib/LeXtudio.EmbeddedGit.dll'
    Write-File 'ios/native/libembedded-git.a'
    foreach ($file in 'win-x64/embedded-git.dll', 'win-arm64/embedded-git.dll', 'osx-arm64/libembedded-git.dylib', 'linux-x64/libembedded-git.so', 'linux-arm64/libembedded-git.so') { Write-File "ios/tests/$file" }
    Write-Licenses ios libgit2 'GPL-2.0-only WITH GCC-exception-2.0'
    foreach ($name in 'git', 'git-remote-http', 'git-sh-i18n--envsubst', 'curl', 'jq', 'rg') { Write-File "android/lib/arm64-v8a/lib$name.so" }
    Write-File 'android/git-core/git-sh-setup'
    Write-Licenses android git 'GPL-2.0-only'
}
function Test-Case([string]$name, [scriptblock]$change, [string]$expected) {
    Reset-Files
    & $change
    $message = ''
    try { & $pack -CheckOnly -Artifacts $root } catch { $message = "$_" }
    Test-Value $name $message $expected
}
function Test-Value([string]$name, [string]$value, [string]$expected) {
    if ($value -clike $expected) { "passed: $name" } else { $script:failed++; "FAILED: $name`: '$value' instead of '$expected'" }
}

try {
    Test-Case 'all is there' { } ''
    Test-Case 'a program is missing' { [IO.File]::Delete("$root/browser/sed.wasm") } 'browser lacks sed.wasm.'
    Test-Case 'a program for Android is missing' { [IO.File]::Delete("$root/android/lib/arm64-v8a/librg.so") } 'android lacks lib/arm64-v8a/librg.so.'
    Test-Case 'a platform is missing' { [IO.Directory]::Delete("$root/ios", $true) } '* has no ios.'
    Test-Case 'git under the GPL for iOS' { Write-Licenses ios git 'GPL-2.0-only' } 'ios must not have git: GPL-2.0-only.'
    Test-Case 'LibXDiff for iOS' { Write-Licenses ios LibXDiff 'LGPL-2.1-or-later' } 'ios must not have LibXDiff: LGPL-2.1-or-later.'
    Test-Case 'a program of git for iOS' { Write-File 'ios/native/libgit.a' } 'ios/native/libgit.a does not belong*'
    Test-Case 'a library for tests is missing' { [IO.File]::Delete("$root/ios/tests/win-arm64/embedded-git.dll") } 'ios lacks tests/win-arm64/embedded-git.dll.'
    Test-Case 'another file for tests' { Write-File 'ios/tests/linux-x64/git' } 'ios/tests/linux-x64/git does not belong*'
    Test-Case 'a text that is not on the list' { Write-File 'ios/THIRD-PARTY-NOTICES/other/COPYING' } '*other/COPYING is not in licenses.json.'
    Test-Case 'a text that is missing' { [IO.File]::Delete("$root/android/THIRD-PARTY-NOTICES/git/COPYING") } 'android/licenses.json: *COPYING of git is not there.'

    Reset-Files
    & $pack -Artifacts $root -Version 0.0.1 | Out-Null
    $unpacked = "$root/unpacked"
    [IO.Compression.ZipFile]::ExtractToDirectory("$root/packages/LeXtudio.CommandTools.0.0.1.nupkg", $unpacked)
    Test-Value 'nothing for every project' ([IO.Directory]::GetDirectories($unpacked).ForEach({ [IO.Path]::GetFileName($_) }).Where({ $_ -cin 'lib', 'runtimes', 'content', 'contentFiles' }) -join ' ') ''
    Write-File 'project/project.proj' "<Project><Import Project=`"$unpacked/buildTransitive/LeXtudio.CommandTools.targets`" /></Project>"
    $cases = @(
        @{ Name = 'a project without a platform'; Folder = ''; Items = '' }
        @{ Name = 'browser'; Set = 'TargetPlatformIdentifier=browser'; Folder = 'browser'; Items = '' }
        @{ Name = 'Blazor'; Set = 'RuntimeIdentifier=browser-wasm'; Folder = 'browser'; Items = '' }
        @{ Name = 'Android'; Set = 'TargetPlatformIdentifier=android'; Folder = 'android'; Items = 'libcurl.so libgit-remote-http.so libgit-sh-i18n--envsubst.so libgit.so libjq.so librg.so' }
        @{ Name = 'a library for Android'; Set = 'CommandToolsPlatform=android'; Folder = 'android'; Items = '' }
        @{ Name = 'iOS'; Set = 'TargetPlatformIdentifier=ios;RuntimeIdentifier=ios-arm64'; Folder = 'ios'; Items = 'embedded_git_run LeXtudio.EmbeddedGit libembedded-git.a' }
        @{ Name = 'a library for iOS'; Set = 'CommandToolsPlatform=ios'; Folder = 'ios'; Items = 'LeXtudio.EmbeddedGit' }
        @{ Name = 'tests of the library for iOS'; Set = 'CommandToolsPlatform=ios-tests'; Folder = 'ios'
           Items = 'LeXtudio.EmbeddedGit runtimes/linux-arm64/native/libembedded-git.so runtimes/linux-x64/native/libembedded-git.so runtimes/osx-arm64/native/libembedded-git.dylib runtimes/win-arm64/native/embedded-git.dll runtimes/win-x64/native/embedded-git.dll' })
    foreach ($case in $cases) {
        $set = $case.Set ? @("-p:$($case.Set)") : @()
        $answer = & $dotnet msbuild "$root/project/project.proj" @set -getProperty:CommandToolsFolder '-getItem:AndroidNativeLibrary,NativeReference,ReferenceNativeSymbol,Reference,None' | ConvertFrom-Json
        $folder = $answer.Properties.CommandToolsFolder
        Test-Value "$($case.Name): the folder" ($folder ? [IO.Path]::GetFileName($folder.TrimEnd('/', '\')) : '') $case.Folder
        $names = foreach ($kind in 'AndroidNativeLibrary', 'NativeReference', 'ReferenceNativeSymbol', 'Reference') {
            $answer.Items.$kind.ForEach({ $kind -ceq 'Reference' ? $_.Identity : [IO.Path]::GetFileName($_.Identity) })
        }
        $names = @($names) + @($answer.Items.None.ForEach({ $_.Link.Replace('\', '/') }))
        Test-Value "$($case.Name): the items" (($names.Where({ $_ }) | Sort-Object) -join ' ') $case.Items
    }
}
finally { if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root, $true) } }
if ($failed) { throw "$failed tests failed." }
