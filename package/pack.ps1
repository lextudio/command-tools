#!/usr/bin/env pwsh
# Checks the platform folders in artifacts/ and makes the package of them: pack.ps1 [-Allow android,ios] [-Tag v0.1.0] [-Version <another, to try it>] [-CheckOnly]
# -Allow names the platforms that may be missing.
param([string[]]$Allow = @(), [string]$Tag, [string]$Version, [switch]$CheckOnly, [string]$Artifacts = "$PSScriptRoot/../artifacts")

$ErrorActionPreference = 'Stop'
$Allow = @($Allow.ForEach({ $_.Split(',') }))  # `pwsh pack.ps1` gives one text.
$Artifacts = [IO.Path]::GetFullPath($Artifacts)
$project = "$PSScriptRoot/LeXtudio.CommandTools.csproj"
$notices = 'THIRD-PARTY-NOTICES/*'

$embeddedGitForTests = 'tests/win-x64/embedded-git.dll', 'tests/win-arm64/embedded-git.dll', 'tests/osx-arm64/libembedded-git.dylib', 'tests/linux-x64/libembedded-git.so',
    'tests/linux-arm64/libembedded-git.so'

# What a platform must have, and all that it may have beside its licenses.
$platforms = [ordered]@{
    browser = @{
        Wanted = @('client.js', 'worker.js', 'commands.js', 'wasi.js', 'memory-files.js', 'changes.js', 'commands.json', 'git/git.js', 'git/program.js', 'git/program.wasm') +
            (Get-Content "$PSScriptRoot/../web/commands.json" -Raw | ConvertFrom-Json).PSObject.Properties.Name
        Allowed = '*.js', '*.wasm', 'commands.json'
    }
    android = @{
        Wanted = @('git', 'git-remote-http', 'git-sh-i18n--envsubst', 'curl', 'jq', 'rg').ForEach({ "lib/arm64-v8a/lib$_.so" }) + 'git-core/git-sh-setup'
        Allowed = 'lib/arm64-v8a/*.so', 'git-core/*'
    }
    # Nothing under the GPL may get into an application for iOS. libgit2 has an exception for programs that are linked with it. LibXDiff, a part of it
    # under the LGPL, is not covered by that: as long as it is compiled in, no package can be made with ios.
    ios = @{
        Wanted = @('lib/LeXtudio.EmbeddedGit.dll', 'native/libembedded-git.a') + $embeddedGitForTests
        Allowed = @('lib/LeXtudio.EmbeddedGit.dll', 'lib/LeXtudio.EmbeddedGit.xml', 'lib/LeXtudio.EmbeddedGit.pdb', 'native/libembedded-git.a') + $embeddedGitForTests
        MayHaveGpl = @('libgit2')
    }
}

function Test-Platform([string]$name) {
    $platform = $platforms[$name]
    $folder = "$Artifacts/$name"
    $files = @([IO.Directory]::GetFiles($folder, '*', [IO.SearchOption]::AllDirectories)).ForEach({ [IO.Path]::GetRelativePath($folder, $_).Replace('\', '/') })
    foreach ($file in $platform.Wanted + 'licenses.json') { if ($file -cnotin $files) { throw "$name lacks $file." } }
    $entries = @(Get-Content "$folder/licenses.json" -Raw | ConvertFrom-Json)
    foreach ($entry in $entries) {
        foreach ($property in 'name', 'version', 'license', 'source', 'texts') { if (-not $entry.$property) { throw "$name/licenses.json: '$($entry.name)' has no $property." } }
        foreach ($text in $entry.texts) { if ($text -cnotin $files -or $text -cnotlike $notices) { throw "$name/licenses.json: $text of $($entry.name) is not there." } }
        if ($platform.ContainsKey('MayHaveGpl') -and $entry.license -match 'GPL' -and $entry.name -cnotin $platform.MayHaveGpl) { throw "$name must not have $($entry.name): $($entry.license)." }
    }
    $known = @($entries.texts) + 'licenses.json'
    foreach ($file in $files) {
        if ($file -cin $known) { continue }
        if ($file -clike $notices) { throw "$name/$file is not in licenses.json." }
        if (-not $platform.Allowed.Where({ $file -clike $_ }, 'First')) { throw "$name/$file does not belong into the package: see pack.ps1." }
    }
    return $files.ForEach({ "$name/$_" })
}

if (-not $Version) { $Version = ([xml][IO.File]::ReadAllText($project)).SelectSingleNode('//Version').InnerText }
if ($Tag -and $Tag -cne "v$Version") { throw "The tag $Tag is not that of version $Version." }
$wanted = foreach ($name in $platforms.Keys) {
    if ([IO.Directory]::Exists("$Artifacts/$name")) { Test-Platform $name }
    elseif ($name -cnotin $Allow) { throw "$Artifacts has no $name." }
}
if ($CheckOnly) { return }

$output = "$Artifacts/packages"
if ([IO.Directory]::Exists($output)) { [IO.Directory]::Delete($output, $true) }
$dotnet = $env:DOTNET ? $env:DOTNET : 'dotnet'
& $dotnet pack $project -c Release -o $output --nologo -v:q "-p:Version=$Version" "-p:Platforms=$Artifacts/"
if ($LASTEXITCODE -ne 0) { throw 'Not packed.' }

$package = "$output/LeXtudio.CommandTools.$Version.nupkg"
$archive = [IO.Compression.ZipFile]::OpenRead($package)
try { $entries = $archive.Entries.FullName.ForEach({ [Uri]::UnescapeDataString($_) }) } finally { $archive.Dispose() }
$missing = @($wanted; 'LICENSE', 'LICENSES.md', 'README.md', 'buildTransitive/LeXtudio.CommandTools.targets').Where({ $_ -cnotin $entries })
if ($missing) { throw "The package lacks $($missing -join ', ')." }
$others = $entries.Where({ $_ -cmatch '^(browser|android|ios)/' -and $_ -cnotin $wanted })
if ($others) { throw "The package has $($others -join ', ')." }
"$package`: $([Math]::Round([IO.FileInfo]::new($package).Length / 1MB, 1)) MB"
