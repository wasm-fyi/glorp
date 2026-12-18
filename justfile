set shell := ["zsh", "-cu"]

default:
    @just --list

# Detect installed compilers, linkers, and Wasm reference engines
doctor:
    node scripts/toolchains.mjs

# Build all workloads across v1, v2, and v3
build jobs="8":
    node scripts/build-all.mjs build --all -j {{jobs}}

# Build a single tier (v1, v2, or v3)
build-tier tier jobs="8":
    node scripts/build-all.mjs build {{tier}} -j {{jobs}}

# Strictly validate and dual-oracle verify all workloads (V8 + Wasmtime)
verify target="--all" jobs="8":
    node scripts/verify.mjs {{target}} -j {{jobs}}

# Generate wasm.fyi schema 2 manifests & catalogs for v1, v2, v3, and combined root
manifest:
    node scripts/gen-manifest.mjs

# Audit opcode, proposal, language, category, and size coverage
coverage *args:
    node scripts/coverage-report.mjs {{args}}

# Print concise corpus statistics
stats:
    node scripts/coverage-report.mjs

# Clean intermediate build artifacts across all workloads
clean jobs="8":
    node scripts/build-all.mjs clean --all -j {{jobs}}
