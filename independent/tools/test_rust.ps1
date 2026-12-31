param([string]$LlvmBin = "$env:LOCALAPPDATA/Temp/H6Link-llvm-mingw-20261215/llvm-mingw-20261215-ucrt-x86_64/bin")
$ErrorActionPreference = 'Stop'
$linker = Join-Path $LlvmBin 'x86_64-w64-mingw32-clang.exe'
if (-not (Test-Path -LiteralPath $linker)) { throw "LLVM-MinGW linker missing at $linker" }
$previousPath = $env:PATH
$previousLinker = $env:CARGO_TARGET_X86_64_PC_WINDOWS_GNULLVM_LINKER
try {
    $env:PATH = "$LlvmBin;$env:PATH"
    $env:CARGO_TARGET_X86_64_PC_WINDOWS_GNULLVM_LINKER = $linker
    cargo test --manifest-path "$PSScriptRoot/../../Cargo.toml" --target x86_64-pc-windows-gnullvm --workspace
    if ($LASTEXITCODE -ne 0) { throw 'Rust protocol tests failed' }
    cargo clippy --manifest-path "$PSScriptRoot/../../Cargo.toml" --target x86_64-pc-windows-gnullvm --workspace --all-targets -- -D warnings
    if ($LASTEXITCODE -ne 0) { throw 'Rust lint failed' }
} finally {
    $env:PATH = $previousPath
    $env:CARGO_TARGET_X86_64_PC_WINDOWS_GNULLVM_LINKER = $previousLinker
}
