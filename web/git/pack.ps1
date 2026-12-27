#!/usr/bin/env pwsh
# Makes the package from artifacts/browser: pack.ps1 [-Tag v2.98.0] [-Version <another version, to try it>]
param([string]$Tag, [string]$Version)

$ErrorActionPreference = 'Stop'
$project = "$PSScriptRoot/LeXtudio.WebGit.csproj"
$dotnet = $env:DOTNET ? $env:DOTNET : 'dotnet'
if (-not $Version) { $Version = ([xml][IO.File]::ReadAllText($project)).SelectSingleNode('//Version').InnerText }
if ($Tag -and $Tag -cne "v$Version") { throw "The tag $Tag is not that of version $Version." }
$git = (Get-Content "$PSScriptRoot/sources.json" -Raw | ConvertFrom-Json).git.version
if (-not $Version.StartsWith($git, 'Ordinal')) { throw "Version $Version is not one of git $git." }

$output = "$PSScriptRoot/artifacts/packages"
if ([IO.Directory]::Exists($output)) { [IO.Directory]::Delete($output, $true) }
& $dotnet pack $project -c Release -o $output --nologo -v:q "-p:Version=$Version"
if ($LASTEXITCODE -ne 0) { throw 'Not packed.' }

$wanted = 'browser/git.js', 'browser/program.js', 'browser/program.wasm', 'patches/git-wasm.patch', 'licenses/git.txt', 'licenses/zlib.txt'
$package = "$output/LeXtudio.WebGit.$Version.nupkg"
$archive = [IO.Compression.ZipFile]::OpenRead($package)
try { $missing = $wanted.Where({ $_ -cnotin $archive.Entries.FullName }) } finally { $archive.Dispose() }
if ($missing) { throw "The package lacks $($missing -join ', ')." }
"$package`: $([Math]::Round([IO.FileInfo]::new($package).Length / 1MB, 1)) MB"
