#!/usr/bin/env pwsh
# Makes the package from artifacts/native: pack.ps1 [-Tag v2.98.0] [-Version <another version, to try it>]
param([string]$Tag, [string]$Version)

$ErrorActionPreference = 'Stop'
$project = "$PSScriptRoot/LeXtudio.AndroidGit.csproj"
$dotnet = $env:DOTNET ? $env:DOTNET : 'dotnet'
if (-not $Version) { $Version = ([xml][IO.File]::ReadAllText($project)).SelectSingleNode('//Version').InnerText }
if ($Tag -and $Tag -cne "v$Version") { throw "The tag $Tag is not that of version $Version." }
$git = (Get-Content "$PSScriptRoot/sources.json" -Raw | ConvertFrom-Json).git.version
if (-not $Version.StartsWith($git, 'Ordinal')) { throw "Version $Version is not one of git $git." }

$output = "$PSScriptRoot/artifacts/packages"
if ([IO.Directory]::Exists($output)) { [IO.Directory]::Delete($output, $true) }
& $dotnet pack $project -c Release -o $output --nologo -v:q "-p:Version=$Version"
if ($LASTEXITCODE -ne 0) { throw 'Not packed.' }

$wanted = 'runtimes/android-arm64/native/libgit.so', 'runtimes/android-arm64/native/libgit-remote-http.so', 'runtimes/android-arm64/native/libgit-sh-i18n--envsubst.so',
    'git-core/git-submodule', 'git-core/git-sh-setup', 'git-core/git-sh-i18n', 'licenses/git.txt', 'licenses/curl.txt', 'licenses/mbedtls.txt'
$package = "$output/LeXtudio.AndroidGit.$Version.nupkg"
$archive = [IO.Compression.ZipFile]::OpenRead($package)
try { $missing = $wanted.Where({ $_ -cnotin $archive.Entries.FullName }) } finally { $archive.Dispose() }
if ($missing) { throw "The package lacks $($missing -join ', ')." }
"$package`: $([Math]::Round([IO.FileInfo]::new($package).Length / 1MB, 1)) MB"
