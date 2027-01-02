$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

Write-Host "=== Installing frontend dependencies ==="
npm install
Write-Host "=== Building frontend ==="
npm run build
Write-Host "=== Running Rust unit tests ==="
cargo test --manifest-path src-tauri/Cargo.toml
Write-Host "=== Building Tauri installer (.msi / .exe) ==="
npx tauri build
Write-Host "=== Done! Artifacts in src-tauri/target/release/bundle/ ==="
