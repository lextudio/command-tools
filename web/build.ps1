#!/usr/bin/env pwsh
# Makes the platform folder artifacts/browser: git with git/build.ps1, and the commands of uutils from externals/. For Linux, with rustup, whose toolchain of
# the version in rust.ps1 has to be there (rustup toolchain install <rust> --profile minimal --target wasm32-wasip1), and what git/build.ps1 needs.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../common.ps1" browser
. "$PSScriptRoot/../rust.ps1"
$sources = Get-Content "$PSScriptRoot/sources.json" -Raw | ConvertFrom-Json
$target = 'wasm32-wasip1'
$work = "$artifacts/work/uutils"
$output = "$artifacts/browser"
if (-not $IsLinux) { throw 'The tools in sources.json are for Linux.' }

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

$packages = foreach ($project in $sources.projects) {
    Write-Host "> $($project.name) $($project.version)"
    $folder = "$work/$($project.name)"
    Copy-Source $project.folder $folder
    $features = $project.features ? @('--no-default-features', '--features', $project.features) : @()
    Invoke-Program cargo (@("+$rustVersion", 'build', '--release', '--locked', '--target', $target, '--manifest-path', "$folder/Cargo.toml",
        '--package', $project.name, '--bin', $project.program) + $features)
    Invoke-Program "$binaryen/bin/wasm-opt" '-O2', '--strip-debug', '--strip-producers', "$folder/target/$target/release/$($project.program).wasm", '-o', "$output/$($project.program).wasm"
    foreach ($package in Get-Packages $folder $project.name $target $features) {
        $package
        Add-Component crates.io $package.name $package.version $project.folder
    }
    $texts = @{}
    foreach ($file in [IO.Directory]::GetFiles($folder, 'LICENSE*')) { $texts[[IO.Path]::GetFileName($file)] = $file }
    Add-License "uutils $($project.folder)" $project.version ($texts.Count -gt 1 ? 'MIT OR Apache-2.0' : 'MIT') (Get-SourceAddress $project.folder) $texts
}

Add-RustLicenses $packages
Add-License 'wasi-libc' 'wasi-sdk-34' 'MIT, Apache-2.0 WITH LLVM-exception and others: see the text' 'https://github.com/WebAssembly/wasi-libc' @{ 'LICENSES.txt' = "$PSScriptRoot/licenses/wasi-libc.txt" }
foreach ($file in [IO.Directory]::GetFiles("$PSScriptRoot/src")) { [IO.File]::Copy($file, "$output/$([IO.Path]::GetFileName($file))") }
[IO.File]::Copy("$PSScriptRoot/commands.json", "$output/commands.json")
Show-Files $output
