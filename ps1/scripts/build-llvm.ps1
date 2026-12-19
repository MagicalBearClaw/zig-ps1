<#
.SYNOPSIS
  Build LLVM, Clang and LLD as static libraries for Zig and install them to a prefix.

.DESCRIPTION
  Zig links LLVM into the compiler and needs every default target, so the
  MIPS-only development build of the fork cannot be used. This builds a
  separate tree: all targets, Release, static libraries, static MSVC runtime
  (/MT), and no zlib, zstd, libxml2 or DIA dependency.

.EXAMPLE
  ps1\scripts\build-llvm.ps1 -SourceDir G:\git\llvm-project-ps1-mips -Prefix G:\git\ps1-tools\llvm-ps1-mt
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    # llvm-project checkout.
    [Parameter(Mandatory)][string]$SourceDir,
    # Install prefix, for build-zig.ps1 -LlvmPrefix.
    [Parameter(Mandatory)][string]$Prefix,
    # Build directory. Defaults to <SourceDir>\build-zig-llvm.
    [string]$BuildDir,
    # Build with LLVM assertions, for work on the LLVM fork.
    [switch]$Assertions,
    # Checkout of the LLVM fork, for ps1-env.ps1.
    [string]$LlvmFork = 'G:\git\llvm-project-ps1-mips'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $LlvmFork 'ps1\scripts\ps1-env.ps1')

if (-not $BuildDir) { $BuildDir = Join-Path $SourceDir 'build-zig-llvm' }

$cmakeArgs = @(
    '-G', 'Ninja', '-S', (Join-Path $SourceDir 'llvm'), '-B', $BuildDir,
    "-DCMAKE_INSTALL_PREFIX=$($Prefix -replace '\\', '/')",
    '-DCMAKE_BUILD_TYPE=Release',
    "-DLLVM_ENABLE_ASSERTIONS=$(if ($Assertions) { 'ON' } else { 'OFF' })",
    '-DLLVM_ENABLE_PROJECTS=clang;lld',
    '-DLLVM_TARGETS_TO_BUILD=all',
    '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded',

    # The same compiler and cache as the fork's development build.
    '-DCMAKE_C_COMPILER=clang-cl', '-DCMAKE_CXX_COMPILER=clang-cl', '-DLLVM_USE_LINKER=lld',
    '-DCMAKE_C_COMPILER_LAUNCHER=sccache', '-DCMAKE_CXX_COMPILER_LAUNCHER=sccache',
    '-DLLVM_USE_RELATIVE_PATHS_IN_FILES=ON',
    '-DLLVM_PARALLEL_LINK_JOBS=4',

    # No host dependencies for Zig to find and link.
    '-DLLVM_ENABLE_ZLIB=OFF', '-DLLVM_ENABLE_ZSTD=OFF', '-DLLVM_ENABLE_LIBXML2=OFF',
    '-DLLVM_ENABLE_DIA_SDK=OFF',

    # Libraries and headers only. llvm-config and llvm-tblgen are added below.
    '-DLLVM_BUILD_TOOLS=OFF', '-DLLVM_BUILD_UTILS=OFF', '-DCLANG_BUILD_TOOLS=OFF',
    '-DLLD_BUILD_TOOLS=OFF', '-DLLVM_TOOL_LTO_BUILD=OFF', '-DLLVM_TOOL_REMARKS_SHLIB_BUILD=OFF',
    '-DLLVM_BUILD_LLVM_C_DYLIB=OFF', '-DLLVM_INCLUDE_TESTS=OFF',
    '-DLLVM_INCLUDE_BENCHMARKS=OFF', '-DLLVM_INCLUDE_EXAMPLES=OFF', '-DLLVM_INCLUDE_DOCS=OFF'
)

$sw = [Diagnostics.Stopwatch]::StartNew()
cmake @cmakeArgs
if ($LASTEXITCODE -ne 0) { throw "CMake configure failed ($LASTEXITCODE)." }

# Each compile opens a TCP connection to the sccache server. With thousands of
# them in a short time, Windows sometimes refuses one (error 10048) and that
# compile fails. Run ninja again for that error only.
for ($attempt = 1; ; $attempt++) {
    ninja -C $BuildDir install llvm-config llvm-tblgen 2>&1 | Tee-Object -Variable ninjaLog | Out-Host
    $code = $LASTEXITCODE
    if ($code -eq 0) { break }
    $errors = @($ninjaLog | Where-Object { "$_" -match '\berror\b.*:' -or "$_" -match ': error' })
    $other = @($errors | Where-Object { "$_" -notmatch 'os error 10048' })
    if ($attempt -ge 10 -or -not $errors -or $other) { throw "LLVM build failed ($code)." }
    Write-Host "sccache could not connect (os error 10048); retrying ($attempt)."
    Start-Sleep -Seconds 30
}

# build-zig.ps1 asks llvm-config for the libraries, and Zig's
# update_cpu_features tool runs llvm-tblgen.
New-Item -ItemType Directory -Force (Join-Path $Prefix 'bin') | Out-Null
Copy-Item (Join-Path $BuildDir 'bin\llvm-config.exe'), (Join-Path $BuildDir 'bin\llvm-tblgen.exe') `
    (Join-Path $Prefix 'bin')

Write-Host ("LLVM {0} installed in {1} ({2:hh\:mm\:ss})" -f
    (& (Join-Path $Prefix 'bin\llvm-config.exe') --version), $Prefix, $sw.Elapsed)
