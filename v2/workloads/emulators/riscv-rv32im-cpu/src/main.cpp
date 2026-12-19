#include "cpu.hpp"
#include "programs.hpp"
#include "glorp_shim.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void  operator delete(void* p) noexcept { glorp_free(p); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void  operator delete[](void* p) noexcept { glorp_free(p); }

static inline uint64_t mix64(uint64_t h, uint64_t v) {
    h ^= v;
    h *= 0x100000001b3ULL;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdULL;
    h ^= h >> 33;
    return h;
}

static uint64_t hash_cpu(const rv32::Cpu& cpu, uint64_t h) {
    for (int i = 0; i < 32; i++) {
        h = mix64(h, cpu.x[i]);
    }
    h = mix64(h, cpu.pc);
    h = mix64(h, cpu.csr.mcycle);
    h = mix64(h, cpu.csr.minstret);
    h = mix64(h, cpu.csr.trap_count);
    h = mix64(h, (static_cast<uint64_t>(cpu.ecall_count) << 32) | cpu.ebreak_count);
    h = mix64(h, (static_cast<uint64_t>(cpu.illegal_count) << 32) | cpu.m_ext_count);
    h = mix64(h, cpu.bus.digest_ram());
    return h;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    rv32::Cpu cpu;
    cpu.init();
    if (!cpu.bus.ram) return 0xDEAD0001ULL;

    uint64_t h = 0xcbf29ce484222325ULL;

    // 1. M-mode trap handler + ECALL/EBREAK/Illegal insn recovery
    rv32::load_trap_and_syscall_program(cpu);
    cpu.run(50000u);
    if (!cpu.halted || cpu.ecall_count != 25u || cpu.ebreak_count != 24u || cpu.illegal_count != 24u) {
        return 0xDEAD0010ULL;
    }
    // Check s0: sum_{k=0}^{23} (7 + 3*k)*5 = 5 * (24*7 + 3 * 23*24/2) = 5 * (168 + 828) = 4980
    if (cpu.x[8] != 4980u || cpu.x[9] != 24u || cpu.x[18] != 24u) {
        return 0xDEAD0011ULL;
    }
    h = hash_cpu(cpu, h);

    // 2. RV32M edge cases + MUL/MULH/DIV/REM kernel
    rv32::load_m_ext_math_program(cpu);
    cpu.run(50000u);
    if (!cpu.halted || cpu.x[5] != 0x80000000u || cpu.x[6] != 0u || cpu.x[7] != 0xFFFFFFFFu) {
        return 0xDEAD0020ULL;
    }
    h = hash_cpu(cpu, h);

    // 3. In-place insertion sort on 192 signed 32-bit integers in 1MB RAM + LB/LH/LBU scan
    rv32::load_mergesort_program(cpu);
    cpu.run(500000u);
    if (!cpu.halted) return 0xDEAD0030ULL;
    for (uint32_t i = 0; i < 191u; i++) {
        int32_t a = static_cast<int32_t>(cpu.bus.load32(0x20000u + i * 4u));
        int32_t b = static_cast<int32_t>(cpu.bus.load32(0x20000u + (i + 1u) * 4u));
        if (a > b) return 0xDEAD0031ULL;
    }
    h = hash_cpu(cpu, h);

    return h;
}
