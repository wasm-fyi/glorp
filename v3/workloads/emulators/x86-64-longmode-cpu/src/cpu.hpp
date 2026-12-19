#pragma once

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

namespace x64 {

// Architectural x86-64 General-Purpose Register indices
enum Reg : uint8_t {
    RAX = 0, RCX = 1, RDX = 2, RBX = 3,
    RSP = 4, RBP = 5, RSI = 6, RDI = 7,
    R8  = 8, R9  = 9, R10 = 10, R11 = 11,
    R12 = 12, R13 = 13, R14 = 14, R15 = 15
};

// RFLAGS bit definitions
constexpr uint64_t FLAG_CF = (1ULL << 0);
constexpr uint64_t FLAG_PF = (1ULL << 2);
constexpr uint64_t FLAG_AF = (1ULL << 4);
constexpr uint64_t FLAG_ZF = (1ULL << 6);
constexpr uint64_t FLAG_SF = (1ULL << 7);
constexpr uint64_t FLAG_DF = (1ULL << 10);
constexpr uint64_t FLAG_OF = (1ULL << 11);

// Page Table Entry flags
constexpr uint64_t PTE_P   = (1ULL << 0);  // Present
constexpr uint64_t PTE_RW  = (1ULL << 1);  // Writable
constexpr uint64_t PTE_US  = (1ULL << 2);  // User-accessible
constexpr uint64_t PTE_A   = (1ULL << 5);  // Accessed
constexpr uint64_t PTE_D   = (1ULL << 6);  // Dirty
constexpr uint64_t PTE_PS  = (1ULL << 7);  // Page Size (2MiB/1GiB)
constexpr uint64_t PTE_NX  = (1ULL << 63); // Execute-Disable
constexpr uint64_t PTE_ADDR_MASK = 0x000FFFFFFFFFF000ULL;

// Guest Physical Memory: 512 KiB (128 x 4 KiB physical frames)
constexpr uint32_t PAGE_SIZE      = 4096u;
constexpr uint32_t PHYS_MEM_PAGES = 128u;
constexpr uint32_t PHYS_MEM_SIZE  = PAGE_SIZE * PHYS_MEM_PAGES;

// 64-entry 4-way Set-Associative TLB (16 sets x 4 ways)
constexpr uint32_t TLB_SETS = 16u;
constexpr uint32_t TLB_WAYS = 4u;

struct alignas(16) TlbSet {
    uint32_t vpn_lo[TLB_WAYS]; // Lower 32 bits of (va >> 12)
    uint32_t vpn_hi[TLB_WAYS]; // Upper 16 bits of (va >> 12) | (valid << 31)
    uint32_t pfn[TLB_WAYS];    // Physical frame address (pa & ~0xFFF)
    uint32_t perms[TLB_WAYS];  // bit0: R, bit1: W, bit2: X
    uint8_t  next_victim;
    uint8_t  pad[15];
};

// Fault vectors
constexpr uint32_t VEC_NONE = 0u;
constexpr uint32_t VEC_DE   = 0u;  // Divide Error
constexpr uint32_t VEC_UD   = 6u;  // Invalid Opcode
constexpr uint32_t VEC_GP   = 13u; // General Protection Fault
constexpr uint32_t VEC_PF   = 14u; // Page Fault

struct Cpu {
    uint64_t gpr[16];
    uint64_t rip;
    uint64_t rflags;

    uint64_t cr0;
    uint64_t cr2; // Page Fault Linear Address
    uint64_t cr3; // PML4 Physical Base Address
    uint64_t cr4;
    uint64_t efer;

    uint8_t* phys_mem;
    uint32_t next_free_frame; // Physical frame bump allocator for page tables & demand paging

    alignas(16) TlbSet tlb[TLB_SETS];

    // Fault / Halt state
    bool     halted;
    bool     fault_pending;
    uint32_t fault_vector;
    uint32_t fault_error;
    uint64_t fault_rip;

    // Demand-paging canonical high-half window
    uint64_t demand_va_base;
    uint64_t demand_va_limit;

    // Architectural & Microarchitectural counters
    uint64_t insns_executed;
    uint64_t tlb_hits;
    uint64_t tlb_misses;
    uint64_t page_walks;
    uint64_t cmov_taken;
    uint64_t cmov_not_taken;
    uint64_t rip_rel_eas;
    uint64_t sib_eas;
    uint64_t pf_handled;
};

// Compute x86-64 even parity of lowest 8 bits using Wasm 3.0 Relaxed SIMD swizzle
static inline bool parity8_relaxed(uint8_t byte) {
    // 16-entry nibble even-parity table (1 = even number of 1 bits, 0 = odd)
    const v128_t lut = wasm_i8x16_const(
        1, 0, 0, 1, 0, 1, 1, 0,
        0, 1, 1, 0, 1, 0, 0, 1
    );
    const v128_t idx = wasm_i8x16_const(
        0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0
    );
    v128_t nib = wasm_i8x16_replace_lane(idx, 0, (int8_t)(byte & 0x0Fu));
    nib = wasm_i8x16_replace_lane(nib, 1, (int8_t)((byte >> 4) & 0x0Fu));
    v128_t p = wasm_i8x16_relaxed_swizzle(lut, nib);
    int8_t p0 = wasm_i8x16_extract_lane(p, 0);
    int8_t p1 = wasm_i8x16_extract_lane(p, 1);
    return (p0 == p1);
}

static inline bool eval_cc(uint64_t rf, uint8_t cc) {
    const bool cf = (rf & FLAG_CF) != 0;
    const bool pf = (rf & FLAG_PF) != 0;
    const bool zf = (rf & FLAG_ZF) != 0;
    const bool sf = (rf & FLAG_SF) != 0;
    const bool of = (rf & FLAG_OF) != 0;
    switch (cc & 0x0Fu) {
        case 0x0: return of;                  // O
        case 0x1: return !of;                 // NO
        case 0x2: return cf;                  // B / NAE / C
        case 0x3: return !cf;                 // AE / NB / NC
        case 0x4: return zf;                  // E / Z
        case 0x5: return !zf;                 // NE / NZ
        case 0x6: return cf || zf;            // BE / NA
        case 0x7: return !cf && !zf;          // A / NBE
        case 0x8: return sf;                  // S
        case 0x9: return !sf;                 // NS
        case 0xA: return pf;                  // P / PE
        case 0xB: return !pf;                 // NP / PO
        case 0xC: return sf != of;            // L / NGE
        case 0xD: return sf == of;            // GE / NL
        case 0xE: return zf || (sf != of);    // LE / NG
        case 0xF: return !zf && (sf == of);   // G / NLE
    }
    return false;
}

static inline void set_flags_zsp(Cpu& cpu, uint64_t res, bool is64) {
    uint64_t rf = cpu.rflags & ~(FLAG_ZF | FLAG_SF | FLAG_PF);
    if (is64) {
        if (res == 0) rf |= FLAG_ZF;
        if (res & (1ULL << 63)) rf |= FLAG_SF;
    } else {
        uint32_t r32 = (uint32_t)res;
        if (r32 == 0) rf |= FLAG_ZF;
        if (r32 & (1u << 31)) rf |= FLAG_SF;
    }
    if (parity8_relaxed((uint8_t)res)) rf |= FLAG_PF;
    cpu.rflags = rf;
}

static inline void set_flags_logic(Cpu& cpu, uint64_t res, bool is64) {
    cpu.rflags &= ~(FLAG_CF | FLAG_OF | FLAG_AF);
    set_flags_zsp(cpu, res, is64);
}

static inline void set_flags_add(Cpu& cpu, uint64_t a, uint64_t b, uint64_t res, bool is64) {
    uint64_t rf = cpu.rflags & ~(FLAG_CF | FLAG_OF | FLAG_AF | FLAG_ZF | FLAG_SF | FLAG_PF);
    if (is64) {
        if (res < a) rf |= FLAG_CF;
        if (((a ^ res) & (b ^ res)) >> 63) rf |= FLAG_OF;
        if (res == 0) rf |= FLAG_ZF;
        if (res >> 63) rf |= FLAG_SF;
    } else {
        uint32_t a32 = (uint32_t)a, b32 = (uint32_t)b, r32 = (uint32_t)res;
        if (r32 < a32) rf |= FLAG_CF;
        if (((a32 ^ r32) & (b32 ^ r32)) >> 31) rf |= FLAG_OF;
        if (r32 == 0) rf |= FLAG_ZF;
        if (r32 >> 31) rf |= FLAG_SF;
    }
    if (((a ^ b ^ res) & 0x10u) != 0) rf |= FLAG_AF;
    if (parity8_relaxed((uint8_t)res)) rf |= FLAG_PF;
    cpu.rflags = rf;
}

static inline void set_flags_sub(Cpu& cpu, uint64_t a, uint64_t b, uint64_t res, bool is64) {
    uint64_t rf = cpu.rflags & ~(FLAG_CF | FLAG_OF | FLAG_AF | FLAG_ZF | FLAG_SF | FLAG_PF);
    if (is64) {
        if (a < b) rf |= FLAG_CF;
        if (((a ^ b) & (a ^ res)) >> 63) rf |= FLAG_OF;
        if (res == 0) rf |= FLAG_ZF;
        if (res >> 63) rf |= FLAG_SF;
    } else {
        uint32_t a32 = (uint32_t)a, b32 = (uint32_t)b, r32 = (uint32_t)res;
        if (a32 < b32) rf |= FLAG_CF;
        if (((a32 ^ b32) & (a32 ^ r32)) >> 31) rf |= FLAG_OF;
        if (r32 == 0) rf |= FLAG_ZF;
        if (r32 >> 31) rf |= FLAG_SF;
    }
    if (((a ^ b ^ res) & 0x10u) != 0) rf |= FLAG_AF;
    if (parity8_relaxed((uint8_t)res)) rf |= FLAG_PF;
    cpu.rflags = rf;
}

} // namespace x64
