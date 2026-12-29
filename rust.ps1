# For the build scripts with programs in Rust, after common.ps1. Needs rustup with the toolchain of this version and the target:
# rustup toolchain install <version> --profile minimal --target <target>
$rustVersion = '1.101.0'

<# Gives the packages that are compiled into a project's program, itself among them. The name is that of its package in the workspace of the folder. #>
function Get-Packages([string]$folder, [string]$name, [string]$target, [string[]]$features) {
    $text = & cargo "+$rustVersion" metadata --format-version 1 --locked --filter-platform $target --manifest-path "$folder/Cargo.toml" @features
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

<# Puts the packages, which may come from several calls of Get-Packages, and the standard library on the platform's list. #>
function Add-RustLicenses([object[]]$packages) {
    $different = @{}
    foreach ($package in $packages) { $different["$($package.name) $($package.version)"] = $package }
    [void][IO.Directory]::CreateDirectory("$artifacts/work")
    Write-Licenses "$artifacts/work/rust-$platform.txt" $different.Values
    Add-License 'Packages of Rust' $rustVersion 'MIT, Apache-2.0 and others: see the text' 'https://crates.io' @{ 'LICENSES.txt' = "$artifacts/work/rust-$platform.txt" }
    $documents = "$(& rustc "+$rustVersion" --print sysroot)/share/doc/rust"
    if ($LASTEXITCODE -ne 0) { throw 'Failed: rustc --print sysroot' }
    Add-License 'Rust' $rustVersion 'MIT OR Apache-2.0' 'https://github.com/rust-lang/rust' @{
        'COPYRIGHT-library.html' = "$documents/COPYRIGHT-library.html"; 'LICENSE-MIT.txt' = "$documents/licenses/MIT.txt"; 'LICENSE-APACHE.txt' = "$documents/licenses/Apache-2.0.txt"
    }
}
