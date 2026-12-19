# zig-ps1 developer tooling

This fork adds PlayStation 1 (R3000A) support to Zig, on top of the
[PS1 LLVM fork](https://github.com/MagicalBearClaw/llvm-project-ps1-mips).

| Branch | Content |
|---|---|
| `ps1/main` | Zig 0.17.1 (`be248cc1`) plus the PS1 changes. The default branch |
| `master` | Upstream's `master` when the fork was made. Not kept up to date |

Upstream is <https://codeberg.org/ziglang/zig>.

## Requirements

* The tools the LLVM fork needs (see `ps1\README.md` there), with the fork
  checked out in `G:\git\llvm-project-ps1-mips`. The scripts here use its
  `ps1-env.ps1`.
* A prebuilt Zig 0.17.x: `winget install zig.zig`.

## Building

```powershell
# 1. LLVM, Clang and LLD libraries with every target. Once per LLVM version.
ps1\scripts\build-llvm.ps1 -SourceDir <llvm-project checkout> -Prefix G:\git\ps1-tools\llvm-22.1.8-mt

# 2. Zig: build\stage3\bin\zig.exe
ps1\scripts\build-zig.ps1 -LlvmPrefix G:\git\ps1-tools\llvm-22.1.8-mt -Test
```

`G:\git\ps1-tools\llvm-22.1.8-mt` is stock LLVM (tag `llvmorg-22.1.8`). Use it
to tell Zig problems from LLVM fork problems.

Measured on a 24-thread, 32 GB machine: about 14 minutes for both Zig stages,
and 5 more for `-Test`, which runs part of the standard library tests (about
880 tests in each native configuration).

## How it is built

* **LLVM needs every default target.** Zig's CMake files reject an LLVM without
  them, so the MIPS-only development build does not work here.
* **Everything uses the MSVC ABI and the static runtime (`/MT`).** LLVM is
  compiled with clang-cl and sccache, as in the LLVM fork. The resulting
  `zig.exe` targets `x86_64-windows-msvc`. Programs it compiles still default
  to `x86_64-windows-gnu`, as with the official Zig.
* **Two stages.** A prebuilt Zig builds stage2, and stage2 builds stage3 from
  the same source.
* **No bootstrap through C.** Zig's CMake build normally turns
  `stage1/zig1.wasm` into C and compiles that. In 0.17.1 the generated `zig2.c`
  does not compile for the MSVC ABI: both cl and clang-cl stop with "abi
  mismatch" on `Zcu.LazySrcLoc.Offset` (24 bytes instead of 16). Upstream's CI
  builds the compiler only for `windows-gnu`.
* **The version is set to `0.17.1`.** With commits on top of the tag, Zig's
  version check would otherwise stop the build.

`build-llvm.ps1` runs ninja again if sccache reports `os error 10048`. Windows
sometimes refuses a connection to the sccache server when thousands are opened
in a short time. Other errors stop the build.
