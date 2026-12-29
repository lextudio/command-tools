#!/usr/bin/env pwsh
# Makes the platform folder artifacts/browser: git with git/build.ps1, and the commands of uutils from externals/. For Linux, with rustup, whose toolchain of
# the version in sources.json has to be there (rustup toolchain install <rust> --profile minimal --target wasm32-wasip1), and what git/build.ps1 needs.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../common.ps1" browser
$sources = Get-Content "$PSScriptRoot/sources.json" -Raw | ConvertFrom-Json
$target = 'wasm32-wasip1'
$work = "$artifacts/work/uutils"
$output = "$artifacts/browser"
if (-not $IsLinux) { throw 'The tools in sources.json are for Linux.' }

function Invoke-Program([string]$program, [string[]]$arguments) {
    & $program @arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Failed: $program $arguments" }
}

<# Gives the folder of a tool of sources.json. #>
function Get-Tool([string]$name) {
    $source = $sources.tools.$name."$([Runtime.InteropServices.RuntimeInformation]::OSArchitecture)"
    if (-not $source) { throw "sources.json has no $name for this processor." }
    $archive = "$artifacts/downloads/" + $source.address.Split('/')[-1]
    if (-not [IO.File]::Exists($archive)) {
        Write-Host "> $($source.address)"
        Invoke-WebRequest $source.address -OutFile "$archive.part"
        [IO.File]::Move("$archive.part", $archive)
    }
    if ((Get-FileHash $archive -Algorithm SHA256).Hash -ine $source.sha256) { throw "$archive is not the file of sources.json" }
    Reset-Folder "$work/$name"
    Invoke-Program tar '-xf', $archive, '-C', "$work/$name", '--strip-components=1'
    return "$work/$name"
}

<# Gives the packages that are compiled into a project's program, itself among them. #>
function Get-Packages([string]$folder, [string]$name, [string[]]$features) {
    $text = & cargo "+$($sources.rust)" metadata --format-version 1 --locked --filter-platform $target --manifest-path "$folder/Cargo.toml" @features
    if ($LASTEXITCODE -ne 0) { throw "Failed: cargo metadata of $name" }
    $all = $text | ConvertFrom-Json -Depth 100 -AsHashtable
    $packages = @{}
    foreach ($package in $all.packages) { $packages[$package.id] = $package }
    $nodes = @{}
    foreach ($node in $all.resolve.nodes) { $nodes[$node.id] = $node }
    $found = @{}
    $next = [Collections.Generic.Queue[string]]::new()
    $next.Enqueue($all.packages.Where({ $_.name -ceq $name -and $_.id -cin $all.workspace_members }, 'First')[0].id)
    while ($next.Count -gt 0) {
        $id = $next.Dequeue()
        if ($found.ContainsKey($id)) { continue }
        $found[$id] = $packages[$id]
        # Those without a kind are neither for the build only nor for tests.
        foreach ($dependency in $nodes[$id].deps) { if ($dependency.dep_kinds.Where({ -not $_.kind })) { $next.Enqueue($dependency.pkg) } }
    }
    return $found.Values
}

<# Writes the licenses of the packages into one file. #>
function Write-Licenses([string]$path, $packages) {
    $text = [Text.StringBuilder]::new()
    foreach ($package in $packages | Sort-Object { $_.name }, { $_.version }) {
        # A choice of licenses is written with OR.
        if (-not $package.license -or ($package.license -cmatch 'GPL' -and $package.license -cnotmatch ' OR ')) { throw "$($package.name) has the license '$($package.license)': look at it" }
        [void]$text.AppendLine("==== $($package.name) $($package.version)").AppendLine("License: $($package.license)").AppendLine("Source: $($package.repository)")
        if ($package.authors) { [void]$text.AppendLine("Authors: $($package.authors -join ', ')") }
        $folder = [IO.Path]::GetDirectoryName($package.manifest_path)
        $files = @(Get-ChildItem $folder -File -Recurse -Depth 2 | Where-Object Name -Match '^(LICEN[SC]E|COPYING|COPYRIGHT|NOTICE|UNLICENSE)' | Sort-Object FullName)
        if (-not $files) { [void]$text.AppendLine('(The package has no license file.)') }
        foreach ($file in $files) {
            [void]$text.AppendLine().AppendLine("-- $([IO.Path]::GetRelativePath($folder, $file.FullName))").AppendLine([IO.File]::ReadAllText($file.FullName).Trim())
        }
        [void]$text.AppendLine()
    }
    [IO.File]::WriteAllText($path, $text.ToString())
}

[void][IO.Directory]::CreateDirectory("$artifacts/downloads")
Reset-Folder $output
Reset-Folder $work
if ([IO.File]::Exists("$artifacts/components/$platform.json")) { [IO.File]::Delete("$artifacts/components/$platform.json") }
& "$PSScriptRoot/git/build.ps1"
$sdk = Get-Tool 'wasi-sdk'
$binaryen = Get-Tool 'binaryen'
Invoke-Program "$sdk/bin/clang" "--target=$target", '-O2', '-Wall', '-Werror', '-c', "$PSScriptRoot/start.c", '-o', "$work/start.o"

# For the parts in C: Oniguruma in grep and find.
$env:WASI_SDK_PATH = $sdk
$env:CC_wasm32_wasip1 = "$sdk/bin/clang"
$env:AR_wasm32_wasip1 = "$sdk/bin/llvm-ar"
$env:CARGO_TARGET_WASM32_WASIP1_RUSTFLAGS = "-C link-arg=$work/start.o"
$env:CARGO_PROFILE_RELEASE_LTO = 'fat'
$env:CARGO_PROFILE_RELEASE_CODEGEN_UNITS = '1'
$env:CARGO_PROFILE_RELEASE_PANIC = 'abort'

$packages = @{}
foreach ($project in $sources.projects) {
    "> $($project.name) $($project.version)"
    $folder = "$work/$($project.name)"
    Copy-Source $project.folder $folder
    $features = $project.features ? @('--no-default-features', '--features', $project.features) : @()
    Invoke-Program cargo (@("+$($sources.rust)", 'build', '--release', '--locked', '--target', $target, '--manifest-path', "$folder/Cargo.toml",
        '--package', $project.name, '--bin', $project.program) + $features)
    Invoke-Program "$binaryen/bin/wasm-opt" '-O2', '--strip-debug', '--strip-producers', "$folder/target/$target/release/$($project.program).wasm", '-o', "$output/$($project.program).wasm"
    foreach ($package in Get-Packages $folder $project.name $features) {
        $packages["$($package.name) $($package.version)"] = $package
        Add-Component crates.io $package.name $package.version $project.folder
    }
    $texts = @{}
    foreach ($file in [IO.Directory]::GetFiles($folder, 'LICENSE*')) { $texts[[IO.Path]::GetFileName($file)] = $file }
    Add-License "uutils $($project.folder)" $project.version ($texts.Count -gt 1 ? 'MIT OR Apache-2.0' : 'MIT') (Get-SourceAddress $project.folder) $texts
}

Write-Licenses "$work/packages.txt" $packages.Values
Add-License 'Packages of Rust' $sources.rust 'MIT, Apache-2.0 and others: see the text' 'https://crates.io' @{ 'LICENSES.txt' = "$work/packages.txt" }
Add-License 'wasi-libc' 'wasi-sdk-34' 'MIT, Apache-2.0 WITH LLVM-exception and others: see the text' 'https://github.com/WebAssembly/wasi-libc' @{ 'LICENSES.txt' = "$PSScriptRoot/licenses/wasi-libc.txt" }
$rust = "$(& rustc "+$($sources.rust)" --print sysroot)/share/doc/rust"
# Of the standard library, which is in every program.
Add-License 'Rust' $sources.rust 'MIT OR Apache-2.0' 'https://github.com/rust-lang/rust' @{
    'COPYRIGHT-library.html' = "$rust/COPYRIGHT-library.html"; 'LICENSE-MIT.txt' = "$rust/licenses/MIT.txt"; 'LICENSE-APACHE.txt' = "$rust/licenses/Apache-2.0.txt"
}
foreach ($file in [IO.Directory]::GetFiles("$PSScriptRoot/src")) { [IO.File]::Copy($file, "$output/$([IO.Path]::GetFileName($file))") }
[IO.File]::Copy("$PSScriptRoot/commands.json", "$output/commands.json")
Show-Files $output
