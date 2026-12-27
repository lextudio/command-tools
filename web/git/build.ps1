#!/usr/bin/env pwsh
# Compiles git for a browser into artifacts/browser, from the release in sources.json, the change in patches/ and zlib/. Needs make, a C compiler
# for the machine itself, and .NET's workload wasm-tools, whose C compiler it uses. DOTNET is the program, if it is not `dotnet`.
$ErrorActionPreference = 'Stop'
$artifacts = "$PSScriptRoot/artifacts"
$output = "$artifacts/browser"
$jobs = [Math]::Max(2, [Environment]::ProcessorCount -shr 1)

function Get-Text([string]$program, [string[]]$arguments) {
    $text = & $program @arguments
    if ($LASTEXITCODE -ne 0) { throw "Failed: $program $arguments" }
    return "$text".Trim()
}

<# What it says is shown only when it fails. #>
function Invoke-Quietly([string]$program, [string[]]$arguments) {
    $said = & $program @arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $said | Select-Object -Last 60 | Out-Host
        throw "Failed: $program $($arguments[0])"
    }
}

function Reset-Folder([string]$folder) {
    if ([IO.Directory]::Exists($folder)) { [IO.Directory]::Delete($folder, $true) }
    [void][IO.Directory]::CreateDirectory($folder)
}

<# Gives the folder of the compiler. It lies in packs of the .NET SDK, and finds its parts through these variables. #>
function Find-Emscripten {
    $dotnet = $env:DOTNET ? $env:DOTNET : 'dotnet'
    $version = Get-Text $dotnet --version
    $line = @(& $dotnet --list-sdks).Where({ $_.StartsWith("$version [", 'Ordinal') }, 'First')
    if (-not $line) { throw "$dotnet does not list its SDK $version" }
    $packs = [IO.Path]::GetFullPath("$($line[0].Substring($version.Length + 2).TrimEnd(']'))/../packs")
    $sdk = [IO.Directory]::GetDirectories($packs, 'Microsoft.NET.Runtime.Emscripten.*.Sdk.*') |
        Sort-Object { [version]([IO.Path]::GetFileName($_) -creplace '^Microsoft\.NET\.Runtime\.Emscripten\.([\d.]+)\.Sdk\..*', '$1') } | Select-Object -Last 1
    if (-not $sdk) { throw "$packs has no C compiler: dotnet workload install wasm-tools" }
    $find = {
        param([string]$part)
        $pack = [IO.Path]::GetDirectoryName($sdk) + '/' + [IO.Path]::GetFileName($sdk).Replace('.Sdk.', ".$part.")
        if (-not [IO.Directory]::Exists($pack)) { return $null }  # Linux uses its own Python.
        $newest = [IO.Directory]::GetDirectories($pack) | Sort-Object { [IO.Directory]::GetLastWriteTimeUtc($_) } | Select-Object -Last 1
        return "$newest/tools"
    }
    $tools = & $find Sdk
    $env:DOTNET_EMSCRIPTEN_LLVM_ROOT = "$tools/bin"
    $env:DOTNET_EMSCRIPTEN_BINARYEN_ROOT = $tools
    $env:DOTNET_EMSCRIPTEN_NODE_JS = "$(& $find Node)/bin/node"
    $env:EM_CONFIG = "$tools/emscripten/.emscripten"
    $env:EM_CACHE = "$(& $find Cache)/emscripten/cache"
    $env:EM_FROZEN_CACHE = '1'
    $env:PYTHONUTF8 = '1'
    if ($python = & $find Python) {
        $env:EMSDK_PYTHON = "$python/bin/python3"
        $env:PATH = "$python/bin" + [IO.Path]::PathSeparator + $env:PATH
    }
    return "$tools/emscripten"
}

$source = (Get-Content "$PSScriptRoot/sources.json" -Raw | ConvertFrom-Json).git
$archive = "$artifacts/downloads/" + $source.address.Split('/')[-1]
[void][IO.Directory]::CreateDirectory("$artifacts/downloads")
if (-not [IO.File]::Exists($archive)) {
    "> $($source.address)"
    Invoke-WebRequest $source.address -OutFile "$archive.part"
    [IO.File]::Move("$archive.part", $archive)
}
if ((Get-FileHash $archive -Algorithm SHA256).Hash -ine $source.sha256) { throw "$archive is not the file of sources.json" }
Reset-Folder "$artifacts/sources"
Reset-Folder $output
Invoke-Quietly tar '-xf', $archive, '-C', "$artifacts/sources"
$git = "$artifacts/sources/git-$($source.version)"
foreach ($patch in [IO.Directory]::GetFiles("$PSScriptRoot/patches", '*.patch')) { Invoke-Quietly patch '-d', $git, '-p1', '-i', $patch }

$emscripten = Find-Emscripten
$options = '-Os -fwasm-exceptions -sSUPPORT_LONGJMP=wasm'
$zlib = "$PSScriptRoot/zlib"
$objects = "$artifacts/sources/zlib"
[void][IO.Directory]::CreateDirectory($objects)
foreach ($file in [IO.Directory]::GetFiles($zlib, '*.c')) {
    Invoke-Quietly "$emscripten/emcc" ($options.Split(' ') + '-DHAVE_UNISTD_H', "-I$zlib", '-c', $file, '-o', "$objects/$([IO.Path]::GetFileName($file)).o")
}
Invoke-Quietly "$emscripten/emar" (@('rcs', "$objects/libz.a") + [IO.Directory]::GetFiles($objects, '*.o'))

"> git $($source.version)"
# Its own SHA-1 finds collisions. A variable on make's command line replaces what the Makefile adds to it, so this one has a file.
[IO.File]::WriteAllText("$git/config.mak", "COMPAT_OBJS += compat/wasm.o`n")
$link = '-sMODULARIZE -sEXPORT_ES6 -sEXPORT_NAME=createInstance -sWASM_ASYNC_COMPILATION=0 -sENVIRONMENT=worker -sALLOW_MEMORY_GROWTH -sMAXIMUM_MEMORY=4GB ' +
    '-sINITIAL_MEMORY=32MB -sSTACK_SIZE=2MB -sINVOKE_RUN=0 -sEXIT_RUNTIME=1 -sFORCE_FILESYSTEM -lproxyfs.js -sEXPORTED_RUNTIME_METHODS=FS,PROXYFS,ENV,callMain ' +
    '-sEXPORTED_FUNCTIONS=_main,_malloc'
Invoke-Quietly make @('-C', $git, "-j$jobs", 'git', 'uname_S=Linux', 'uname_M=wasm32', 'uname_O=Emscripten', "CC=$emscripten/emcc", "AR=$emscripten/emar", 'HOST_CC=cc', 'X=',
    "CFLAGS=$options -I$zlib", "LDFLAGS=$options $link -L$objects", 'EXTLIBS=-lz', 'SHELL_PATH=/bin/sh', 'NO_RUST=1', 'NO_OPENSSL=1', 'NO_CURL=1', 'NO_GETTEXT=1',
    'NO_EXPAT=1', 'NO_PERL=1', 'NO_PYTHON=1', 'NO_TCLTK=1', 'NO_ICONV=1', 'NO_REGEX=NeedsStartEnd', 'NO_MMAP=1', 'NO_PTHREADS=1', 'NO_POSIX_GOODIES=1',
    'NO_UNIX_SOCKETS=1', 'NO_IPV6=1', 'CSPRNG_METHOD=getentropy', 'HAVE_SYNC_FILE_RANGE=', 'HAVE_LIBCHARSET_H=', 'NEEDS_LIBRT=', 'PTHREAD_LIBS=', 'HAVE_SYSINFO=',
    'DEFAULT_PAGER=cat', 'DEFAULT_EDITOR=:')

# A child has to start while its parent waits, so making an instance must not be asynchronous, as Emscripten writes it also for a compiled module.
$script = [IO.File]::ReadAllText("$git/git")
$changes = [ordered]@{
    'async function createInstance(' = 'function createInstance('
    'await run();' = 'run();'
    'return new Promise(resolve=>{instantiateWasm(info,inst=>resolve(receiveInstance(inst)))})' = 'return receiveInstance(instantiateWasm(info))'
}
foreach ($change in $changes.GetEnumerator()) {
    if ($script.Split($change.Key).Length -ne 2) { throw "Emscripten's code has changed: $($change.Key)" }
    $script = $script.Replace($change.Key, $change.Value)
}
[IO.File]::WriteAllText("$output/program.js", $script)
[IO.File]::Copy("$git/git.wasm", "$output/program.wasm")
[IO.File]::Copy("$PSScriptRoot/src/git.js", "$output/git.js")
[void][IO.Directory]::CreateDirectory("$output/licenses")
[IO.File]::Copy("$git/COPYING", "$output/licenses/git.txt")
[IO.File]::Copy("$zlib/LICENSE", "$output/licenses/zlib.txt")
foreach ($file in [IO.Directory]::GetFiles($output)) { '{0}: {1:0} KB' -f [IO.Path]::GetFileName($file), ([IO.FileInfo]::new($file).Length / 1KB) }
