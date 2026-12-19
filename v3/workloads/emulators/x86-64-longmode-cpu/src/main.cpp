#include "cpu.hpp"
#include "mmu.hpp"
#include "exec.hpp"
#include "asm_guest.hpp"

#include "glorp_shim.h"
#include "xxhash.h"

namespace {

static void reset_for_program(x64::Cpu& cpu, uint64_t entry_rip) {
    for (int i = 0; i < 16; i++) cpu.gpr[i] = 0;
    cpu.gpr[x64::RSP] = x64::VA_STACK_TOP;
    cpu.rip = entry_rip;
    cpu.rflags = 0x2ULL;
    cpu.halted = false;
    cpu.fault_pending = false;
    cpu.fault_vector = 0;
    cpu.fault_error = 0;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    auto* phys_mem = static_cast<uint8_t*>(glorp_malloc(x64::PHYS_MEM_SIZE));
    auto* cpu = static_cast<x64::Cpu*>(glorp_malloc(sizeof(x64::Cpu)));
    if (!phys_mem || !cpu) __builtin_trap();

    x64::mmu_init(*cpu, phys_mem);
    x64::build_guest_programs(*cpu);

    XXH64_state_t* hst = XXH64_createState();
    XXH64_reset(hst, 0x64CAFEBABE0064ULL);

    // 1) Run Branchless CMOVcc + SIB Cross-Page Sort
    reset_for_program(*cpu, x64::VA_CODE_SORT);
    x64::cpu_run(*cpu, 500000);
    if (!cpu->halted || cpu->fault_pending) __builtin_trap();
    if (cpu->cmov_taken == 0 || cpu->cmov_not_taken == 0) __builtin_trap();

    // Verify all 160 int64_t elements across the 4KiB page boundary are strictly sorted!
    const uint64_t arr_va = x64::VA_DATA_SORT + 0xDFCULL;
    int64_t prev = 0;
    for (int i = 0; i < 160; i++) {
        uint64_t raw = 0;
        if (!x64::vmem_read64(*cpu, arr_va + (uint64_t)i * 8ULL, raw)) __builtin_trap();
        int64_t cur = (int64_t)raw;
        if (i > 0 && cur < prev) __builtin_trap();
        prev = cur;
        XXH64_update(hst, &raw, sizeof(raw));
    }
    XXH64_update(hst, cpu->gpr, sizeof(cpu->gpr));

    // 2) Run SipHash-2-4 (64-bit RIP-relative constants + R8..R15 + CALL/RET)
    reset_for_program(*cpu, x64::VA_CODE_SIPHASH);
    x64::cpu_run(*cpu, 200000);
    if (!cpu->halted || cpu->fault_pending || cpu->rip_rel_eas == 0) __builtin_trap();
    XXH64_update(hst, cpu->gpr, sizeof(cpu->gpr));

    // 3) Run Demand-Paged High-Half Canonical Space + REP MOVSQ + BSWAP/BSF/BSR
    reset_for_program(*cpu, x64::VA_CODE_DEMAND);
    x64::cpu_run(*cpu, 200000);
    if (!cpu->halted || cpu->fault_pending || cpu->pf_handled != 6) __builtin_trap();
    XXH64_update(hst, cpu->gpr, sizeof(cpu->gpr));

    // 4) Run Recursive Fibonacci + 128-bit CQO/IDIV + MOVSXD + SETcc
    reset_for_program(*cpu, x64::VA_CODE_RECUR);
    x64::cpu_run(*cpu, 200000);
    if (!cpu->halted || cpu->fault_pending) __builtin_trap();
    // Verify fib(16) == 987 in R13!
    if (cpu->gpr[x64::R13] != 987ULL) __builtin_trap();
    XXH64_update(hst, cpu->gpr, sizeof(cpu->gpr));

    // Hash microarchitectural & MMU counters
    const uint64_t stats[9] = {
        cpu->insns_executed,
        cpu->tlb_hits,
        cpu->tlb_misses,
        cpu->page_walks,
        cpu->cmov_taken,
        cpu->cmov_not_taken,
        cpu->rip_rel_eas,
        cpu->sib_eas,
        cpu->pf_handled
    };
    XXH64_update(hst, stats, sizeof(stats));

    uint64_t digest = XXH64_digest(hst);
    XXH64_freeState(hst);
    return digest;
}
