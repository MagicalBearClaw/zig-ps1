<#
.SYNOPSIS
  Check the machine code Zig generates for the PS1.

.DESCRIPTION
  Compiles every ps1\tests\*.zig to an object for mipsel-psx, disassembles it,
  and checks the result against the CHECK lines in the file with LLVM's
  FileCheck. A `// FLAGS:` line adds compiler arguments.

.EXAMPLE
  ps1\scripts\test-codegen.ps1
  ps1\scripts\test-codegen.ps1 -Zig G:\other\zig.exe -Filter r3000a
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    # Defaults to this checkout's stage3.
    [string]$Zig,
    # Directory with FileCheck.exe and llvm-objdump.exe.
    [string]$LlvmTools = 'G:\git\llvm-project-ps1-mips\build\bin',
    # Run only the tests whose file name contains this.
    [string]$Filter = ''
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$build = Join-Path $root 'build'
if (-not $Zig) { $Zig = Join-Path $build 'stage3\bin\zig.exe' }
$fileCheck = Join-Path $LlvmTools 'FileCheck.exe'
$objdump = Join-Path $LlvmTools 'llvm-objdump.exe'
foreach ($tool in $Zig, $fileCheck, $objdump) {
    if (-not (Test-Path $tool)) { throw "$tool not found." }
}

$env:ZIG_GLOBAL_CACHE_DIR = Join-Path $build 'zig-global-cache'
$env:ZIG_LOCAL_CACHE_DIR = Join-Path $build 'zig-local-cache'
$out = Join-Path $build 'ps1-tests'
New-Item -ItemType Directory -Force $out | Out-Null

$tests = @(Get-ChildItem (Join-Path $root 'ps1\tests\*.zig') | Where-Object { $_.BaseName.Contains($Filter) })
if (-not $tests) { throw "No test matches '$Filter'." }

$failed = 0
foreach ($test in $tests) {
    $obj = Join-Path $out "$($test.BaseName).o"
    $dump = Join-Path $out "$($test.BaseName).s"
    $flags = @(Select-String -Path $test -Pattern '^// FLAGS: (.+)$' |
        ForEach-Object { $_.Matches[0].Groups[1].Value.Trim() -split '\s+' })

    & $Zig build-obj --zig-lib-dir (Join-Path $root 'lib') -target mipsel-psx -O ReleaseSmall `
        -fstrip @flags "-femit-bin=$obj" $test.FullName
    $ok = $LASTEXITCODE -eq 0
    if ($ok) {
        & $objdump -d -r -z --no-show-raw-insn --no-addresses $obj | Set-Content $dump
        $ok = $LASTEXITCODE -eq 0
    }
    if ($ok) {
        & $fileCheck "--input-file=$dump" $test.FullName
        $ok = $LASTEXITCODE -eq 0
    }
    Write-Host "$(if ($ok) { 'PASS' } else { 'FAIL' }) $($test.BaseName)"
    if (-not $ok) { $failed++ }
}
Write-Host "$($tests.Count - $failed) passed, $failed failed"
if ($failed) { exit 1 }
