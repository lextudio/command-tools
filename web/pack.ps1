#!/usr/bin/env pwsh
# Makes the package from artifacts/web: pack.ps1 [-Version <another version, to try it>]
param([string]$Version)

$ErrorActionPreference = 'Stop'
$project = "$PSScriptRoot/LeXtudio.CommandTools.Web.csproj"
$dotnet = $env:DOTNET ? $env:DOTNET : 'dotnet'
if (-not $Version) { $Version = ([xml][IO.File]::ReadAllText($project)).SelectSingleNode('//Version').InnerText }

$output = [IO.Path]::GetFullPath("$PSScriptRoot/../artifacts/packages")
if ([IO.Directory]::Exists($output)) { [IO.Directory]::Delete($output, $true) }
& $dotnet pack $project -c Release -o $output --nologo -v:q "-p:Version=$Version"
if ($LASTEXITCODE -ne 0) { throw 'Not packed.' }

$programs = (Get-Content "$PSScriptRoot/commands.json" -Raw | ConvertFrom-Json).PSObject.Properties.Name
$wanted = @($programs; 'client.js', 'worker.js', 'wasi.js', 'memory-files.js', 'changes.js', 'commands.json').ForEach({ "browser/$_" }) +
    'licenses/packages.txt', 'licenses/wasi-libc.txt', 'LICENSE', 'sources.json'
$package = "$output/LeXtudio.CommandTools.Web.$Version.nupkg"
$archive = [IO.Compression.ZipFile]::OpenRead($package)
try { $missing = $wanted.Where({ $_ -cnotin $archive.Entries.FullName }) } finally { $archive.Dispose() }
if ($missing) { throw "The package lacks $($missing -join ', ')." }
"$package`: $([Math]::Round([IO.FileInfo]::new($package).Length / 1MB, 1)) MB"
