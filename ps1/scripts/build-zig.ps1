<#
.SYNOPSIS
  Build Zig from source against an LLVM prefix made by build-llvm.ps1.

.DESCRIPTION
  Builds the compiler twice, both times with the LLVM backend:
    stage2: built by a prebuilt Zig of the same minor version (-HostZig).
    stage3: built by stage2, so the result comes from this source alone.
  The result is <BuildDir>\stage3\bin\zig.exe. It uses this checkout's lib\
  directory, so changes there need no rebuild.

  CMake only finds LLVM and compiles Zig's C++ glue (zigcpp). Its own
  bootstrap through generated C is not used: in Zig 0.17.1 that C does not
  compile for the MSVC ABI ("abi mismatch" on Zcu.LazySrcLoc.Offset, with both
  cl and clang-cl).

.EXAMPLE
  ps1\scripts\build-zig.ps1 -LlvmPrefix G:\git\ps1-tools\llvm-22.1.8-mt
  ps1\scripts\build-zig.ps1 -LlvmPrefix G:\git\ps1-tools\llvm-22.1.8-mt -Test
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)][string]$LlvmPrefix,
    # Checkout root. Defaults to the checkout containing this script.
    [string]$SourceDir = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    # Prebuilt Zig that builds stage2.
    [string]$HostZig = 'zig',
    # Build directory. Defaults to <SourceDir>\build.
    [string]$BuildDir,
    # Build the compiler with its safety checks on (ReleaseSafe).
    [switch]$Safe,
    [switch]$Fresh,
    # Run the smoke tests afterwards.
    [switch]$Test,
    # Checkout of the LLVM fork, for ps1-env.ps1.
    [string]$LlvmFork = 'G:\git\llvm-project-ps1-mips'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $LlvmFork 'ps1\scripts\ps1-env.ps1')

if (-not $BuildDir) { $BuildDir = Join-Path $SourceDir 'build' }
$LlvmPrefix = (Resolve-Path $LlvmPrefix).Path
if (-not (Test-Path (Join-Path $LlvmPrefix 'bin\llvm-config.exe'))) {
    throw "No bin\llvm-config.exe in $LlvmPrefix. Make the prefix with build-llvm.ps1."
}

$hostVersion = & $HostZig version
if ($LASTEXITCODE -ne 0 -or $hostVersion -notmatch '^0\.17\.\d+$') {
    throw "-HostZig must be a Zig 0.17 release; $HostZig is '$hostVersion'."
}

# Keep the caches with the build.
$env:ZIG_GLOBAL_CACHE_DIR = Join-Path $BuildDir 'zig-global-cache'
$env:ZIG_LOCAL_CACHE_DIR  = Join-Path $BuildDir 'zig-local-cache'

$cmakeArgs = @(
    '-G', 'Ninja', '-S', $SourceDir, '-B', $BuildDir,
    '-DCMAKE_BUILD_TYPE=Release',
    "-DCMAKE_PREFIX_PATH=$($LlvmPrefix -replace '\\', '/')",
    '-DCMAKE_C_COMPILER=clang-cl', '-DCMAKE_CXX_COMPILER=clang-cl',
    '-DCMAKE_C_COMPILER_LAUNCHER=sccache', '-DCMAKE_CXX_COMPILER_LAUNCHER=sccache',
    # LLVM is built with /MT; everything linked with it must be too.
    '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded',
    # Zig's "native" means the gnu ABI on Windows, which cannot link MSVC
    # libraries. Naming a target turns llvm-config off, so turn it back on.
    '-DZIG_TARGET_TRIPLE=x86_64-windows-msvc', '-DZIG_TARGET_MCPU=baseline',
    '-DZIG_USE_LLVM_CONFIG=ON', '-DZIG_STATIC_LLVM=ON',
    # Commits on top of the tag would otherwise fail Zig's version check.
    '-DZIG_VERSION=0.17.1',
    '-DZIG_NO_LIB=ON'
)
if ($Fresh) { $cmakeArgs += '--fresh' }

$sw = [Diagnostics.Stopwatch]::StartNew()
cmake @cmakeArgs
if ($LASTEXITCODE -ne 0) { throw "CMake configure failed ($LASTEXITCODE)." }
ninja -C $BuildDir zigcpp
if ($LASTEXITCODE -ne 0) { throw "zigcpp build failed ($LASTEXITCODE)." }

$zigArgs = @(
    'build', "--zig-lib=$(Join-Path $SourceDir 'lib')",
    "-Dconfig_h=$(Join-Path $BuildDir 'config.h')", '-Denable-llvm', '-Dno-lib',
    '-Dtarget=x86_64-windows-msvc', '-Dcpu=baseline', '-Dversion-string=0.17.1',
    "-Doptimize=$(if ($Safe) { 'ReleaseSafe' } else { 'ReleaseFast' })", '-Dstrip'
)
$zig = $HostZig
Push-Location $SourceDir
try {
    foreach ($stage in 'stage2', 'stage3') {
        Write-Host "Building $stage"
        & $zig @zigArgs --prefix (Join-Path $BuildDir $stage)
        if ($LASTEXITCODE -ne 0) { throw "$stage build failed ($LASTEXITCODE)." }
        $zig = Join-Path $BuildDir "$stage\bin\zig.exe"
    }
} finally { Pop-Location }

$version = & $zig version
if ($LASTEXITCODE -ne 0) { throw "$zig does not run ($LASTEXITCODE)." }
Write-Host ("zig {0} built in {1:hh\:mm\:ss}: {2}" -f $version, $sw.Elapsed, $zig)

if ($Test) {
    # A subset of the standard library tests, for the host only.
    $filters = 'mem.', 'fmt.', 'math.', 'hash_map', 'array_list', 'sort.'
    Push-Location $SourceDir
    try {
        & $zig build test-std '-Dversion-string=0.17.1' '-Dtarget=native' '-Dskip-non-native' '-Dno-lib' @($filters | ForEach-Object { "-Dtest-filter=$_" }) --summary all
        if ($LASTEXITCODE -ne 0) { throw "Zig smoke tests failed ($LASTEXITCODE)." }
    } finally { Pop-Location }
}
