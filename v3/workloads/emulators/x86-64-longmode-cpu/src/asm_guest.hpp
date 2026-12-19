#pragma once

#include "cpu.hpp"

namespace x64 {

// Canonical virtual memory layout for x86-64 guest programs
constexpr uint64_t VA_CODE_SORT     = 0x0000000000400000ULL;
constexpr uint64_t VA_CODE_SIPHASH  = 0x0000000000401000ULL;
constexpr uint64_t VA_CODE_DEMAND   = 0x0000000000402000ULL;
constexpr uint64_t VA_CODE_RECUR    = 0x0000000000403000ULL;

constexpr uint64_t VA_DATA_SORT     = 0x0000000000600000ULL; // 2 pages (straddles 0x601000!)
constexpr uint64_t VA_DATA_MSG      = 0x0000000000602000ULL; // 1 page
constexpr uint64_t VA_STACK_BASE    = 0x00007FFFFFFFE000ULL; // 2 pages (0x7FFFFFFFE000..0x800000000000)
constexpr uint64_t VA_STACK_TOP     = 0x00007FFFFFFFFF80ULL;

constexpr uint64_t VA_DEMAND_BASE   = 0xFFFF800000100000ULL; // High-half canonical demand-paged region
constexpr uint64_t VA_DEMAND_LIMIT  = 0xFFFF800000108000ULL; // 8 demand-paged 4KiB pages

// Assemble all 4 guest x86-64 long-mode programs and map their 4-level page tables
void build_guest_programs(Cpu& cpu);

} // namespace x64
