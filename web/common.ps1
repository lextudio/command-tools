# For the build scripts of this folder.
$artifacts = [IO.Path]::GetFullPath("$PSScriptRoot/../artifacts")
$externals = [IO.Path]::GetFullPath("$PSScriptRoot/../externals")
$sources = Get-Content "$PSScriptRoot/sources.json" -Raw | ConvertFrom-Json

function Reset-Folder([string]$folder) {
    if ([IO.Directory]::Exists($folder)) { [IO.Directory]::Delete($folder, $true) }
    [void][IO.Directory]::CreateDirectory($folder)
}

<# Copies the files of a submodule, as they are committed: a build never writes into externals/. #>
function Copy-Source([string]$name, [string]$folder) {
    & git -C "$externals/$name" diff --quiet HEAD
    if ($LASTEXITCODE -ne 0) { throw "externals/$name has changes that are not committed, or is not there: git submodule update --init" }
    Reset-Folder $folder
    & git -C "$externals/$name" checkout-index --all "--prefix=$folder/"
    if ($LASTEXITCODE -ne 0) { throw "externals/$name was not copied." }
}

<# Gives the page with the sources of a submodule, as they are used here. #>
function Get-SourceAddress([string]$name) {
    $address = & git -C "$externals/$name" remote get-url origin
    $commit = & git -C "$externals/$name" rev-parse HEAD
    if ($LASTEXITCODE -ne 0) { throw "externals/$name says nothing about itself." }
    return "$($address -creplace '\.git$')/tree/$commit"
}

<# Copies the texts (name -> file) into THIRD-PARTY-NOTICES and puts the component on the platform's list. #>
function Add-License([string]$name, [string]$version, [string]$license, [string]$source, [hashtable]$texts) {
    $notices = "THIRD-PARTY-NOTICES/$($name.Replace(' ', '-'))"
    [void][IO.Directory]::CreateDirectory("$artifacts/browser/$notices")
    foreach ($text in $texts.Keys) { [IO.File]::Copy($texts[$text], "$artifacts/browser/$notices/$text", $true) }
    $list = "$artifacts/browser/licenses.json"
    $entries = [IO.File]::Exists($list) ? @(Get-Content $list -Raw | ConvertFrom-Json) : @()
    $entries = @($entries.Where({ $_.name -cne $name })) +
        [pscustomobject]@{ name = $name; version = $version; license = $license; source = $source; texts = @($texts.Keys | Sort-Object).ForEach({ "$notices/$_" }) }
    [IO.File]::WriteAllText($list, (ConvertTo-Json @($entries | Sort-Object name) -Depth 4) + "`n")
}

function Show-Files([string]$folder) {
    foreach ($file in [IO.Directory]::GetFiles($folder) | Sort-Object) { '{0}: {1:0} KB' -f [IO.Path]::GetFileName($file), ([IO.FileInfo]::new($file).Length / 1KB) }
}
