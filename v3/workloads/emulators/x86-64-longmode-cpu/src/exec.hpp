#pragma once

#include "cpu.hpp"

namespace x64 {

// Execute x86-64 guest code from cpu.rip until HLT or budget exhaustion
// using Wasm 3.0 [[clang::musttail]] direct-threaded handler dispatch.
uint64_t cpu_run(Cpu& cpu, uint64_t max_insns);

} // namespace x64
