# For the build scripts of all platforms: . common.ps1 <browser, android or ios>
param([Parameter(Mandatory)][string]$platform)
$artifacts = "$PSScriptRoot/artifacts"
$externals = "$PSScriptRoot/externals"

function Reset-Folder([string]$folder) {
    if ([IO.Directory]::Exists($folder)) { [IO.Directory]::Delete($folder, $true) }
    [void][IO.Directory]::CreateDirectory($folder)
}

function Invoke-Program([string]$program, [string[]]$arguments) {
    & $program @arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Failed: $program $arguments" }
}

<# What it says is shown only when it fails. #>
function Invoke-Quietly([string]$program, [string[]]$arguments) {
    $said = & $program @arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $said | Select-Object -Last 60 | Out-Host
        throw "Failed: $program $($arguments[0])"
    }
}

<# Copies a checkout, and those of the submodules in it. #>
function Copy-Checkout([string]$from, [string]$to, [string[]]$without = @()) {
    # A submodule that is not there is an empty folder, where git would speak about the repository around it.
    if (-not (Test-Path "$from/.git")) { throw "$from is not there: git submodule update --init --recursive" }
    & git -C $from diff --quiet HEAD
    if ($LASTEXITCODE -ne 0) { throw "$from has changes that are not committed." }
    & git -C $from checkout-index --all "--prefix=$to/"
    if ($LASTEXITCODE -ne 0) { throw "$from was not copied." }
    foreach ($line in & git -C $from ls-files --stage) {
        if ($line -cmatch '^160000 \w+ \d\t(.+)$') {
            $path = $Matches[1]
            if ($path -cnotin $without) { Copy-Checkout "$from/$path" "$to/$path" }
        }
    }
}

<# Copies the files of a submodule, as they are committed: a build never writes into externals/. `without` names submodules in it that are not needed. #>
function Copy-Source([string]$name, [string]$folder, [string[]]$without = @()) {
    Reset-Folder $folder
    Copy-Checkout "$externals/$name" $folder $without
}

<# Gives the page with the sources of a submodule, as they are used here. #>
function Get-SourceAddress([string]$name) {
    $address = & git -C "$externals/$name" remote get-url origin
    $commit = & git -C "$externals/$name" rev-parse HEAD
    if ($LASTEXITCODE -ne 0) { throw "externals/$name says nothing about itself." }
    return "$($address -creplace '\.git$')/tree/$commit"
}

<# Copies the texts (name -> file) into THIRD-PARTY-NOTICES and puts the component on the platform's list. OpenDevelop finds texts by names such as LICENSE and COPYING. #>
function Add-License([string]$name, [string]$version, [string]$license, [string]$source, [hashtable]$texts) {
    $notices = "THIRD-PARTY-NOTICES/$($name.Replace(' ', '-'))"
    [void][IO.Directory]::CreateDirectory("$artifacts/$platform/$notices")
    foreach ($text in $texts.Keys) { [IO.File]::Copy($texts[$text], "$artifacts/$platform/$notices/$text", $true) }
    $list = "$artifacts/$platform/licenses.json"
    $entries = [IO.File]::Exists($list) ? @(Get-Content $list -Raw | ConvertFrom-Json) : @()
    $entries = @($entries.Where({ $_.name -cne $name })) +
        [pscustomobject]@{ name = $name; version = $version; license = $license; source = $source; texts = @($texts.Keys | Sort-Object).ForEach({ "$notices/$_" }) }
    [IO.File]::WriteAllText($list, (ConvertTo-Json @($entries | Sort-Object name) -Depth 4) + "`n")
}

<# Puts something that is compiled into a program on the platform's list for check-vulnerabilities.ps1. The ecosystem is one of osv.dev: crates.io,
   or GIT with the address of the original project as name and its tag as version. #>
function Add-Component([string]$ecosystem, [string]$name, [string]$version, [string]$usedBy) {
    [void][IO.Directory]::CreateDirectory("$artifacts/components")
    $list = "$artifacts/components/$platform.json"
    $entries = [IO.File]::Exists($list) ? @(Get-Content $list -Raw | ConvertFrom-Json) : @()
    $entry = $entries.Where({ $_.ecosystem -ceq $ecosystem -and $_.name -ceq $name -and $_.version -ceq $version }, 'First')[0]
    if (-not $entry) { $entries += $entry = [pscustomobject]@{ ecosystem = $ecosystem; name = $name; version = $version; usedBy = @() } }
    $entry.usedBy = @(@($entry.usedBy) + $usedBy | Sort-Object -Unique)
    [IO.File]::WriteAllText($list, (ConvertTo-Json @($entries | Sort-Object ecosystem, name, version) -Depth 4) + "`n")
}

function Show-Files([string]$folder) {
    foreach ($file in [IO.Directory]::GetFiles($folder) | Sort-Object) { '{0}: {1:0} KB' -f [IO.Path]::GetFileName($file), ([IO.FileInfo]::new($file).Length / 1KB) }
}
