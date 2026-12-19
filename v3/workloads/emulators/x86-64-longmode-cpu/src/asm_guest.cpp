#include "asm_guest.hpp"
#include "mmu.hpp"

namespace x64 {

// Minimal real x86-64 Long-Mode Machine Code Emitter writing directly to mapped guest VA
class X64Asm {
public:
    Cpu& cpu;
    uint64_t va;

    X64Asm(Cpu& c, uint64_t start_va) : cpu(c), va(start_va) {}

    void b(uint8_t v) {
        vmem_write8(cpu, va++, v);
    }
    void d32(int32_t v) {
        vmem_write32(cpu, va, (uint32_t)v);
        va += 4;
    }
    void q64(uint64_t v) {
        vmem_write64(cpu, va, v);
        va += 8;
    }

    void rex(bool w, uint8_t r, uint8_t x, uint8_t b_reg) {
        uint8_t byte = 0x40u
            | (w ? 0x08u : 0u)
            | ((r & 8u) ? 0x04u : 0u)
            | ((x & 8u) ? 0x02u : 0u)
            | ((b_reg & 8u) ? 0x01u : 0u);
        b(byte);
    }

    static uint8_t modrm(uint8_t mod, uint8_t reg, uint8_t rm) {
        return (uint8_t)(((mod & 3u) << 6) | ((reg & 7u) << 3) | (rm & 7u));
    }

    static uint8_t sib(uint8_t scale_pow, uint8_t idx, uint8_t base) {
        return (uint8_t)(((scale_pow & 3u) << 6) | ((idx & 7u) << 3) | (base & 7u));
    }

    // MOV r64, imm64
    void mov_r64_imm64(uint8_t rd, uint64_t imm) {
        rex(true, 0, 0, rd);
        b((uint8_t)(0xB8u + (rd & 7u)));
        q64(imm);
    }

    // MOV r64, r64
    void mov_r64_r64(uint8_t dst, uint8_t src) {
        rex(true, src, 0, dst);
        b(0x89u);
        b(modrm(3, src, dst));
    }

    // MOV r64, [RIP + disp32] targeting target_va
    void mov_r64_rip(uint8_t dst, uint64_t target_va) {
        rex(true, dst, 0, 0);
        b(0x8Bu);
        b(modrm(0, dst, 5));
        int32_t disp = (int32_t)(int64_t)(target_va - (va + 4));
        d32(disp);
    }

    // LEA r64, [RIP + disp32] targeting target_va
    void lea_r64_rip(uint8_t dst, uint64_t target_va) {
        rex(true, dst, 0, 0);
        b(0x8Du);
        b(modrm(0, dst, 5));
        int32_t disp = (int32_t)(int64_t)(target_va - (va + 4));
        d32(disp);
    }

    // Emit ModR/M + SIB + disp32 for [base + idx*(1<<scale_pow) + disp]
    void emit_sib_ea(uint8_t reg_field, uint8_t base, uint8_t idx, uint8_t scale_pow, int32_t disp) {
        if (disp == 0 && (base & 7u) != 5u) {
            b(modrm(0, reg_field, 4));
            b(sib(scale_pow, idx, base));
        } else if (disp >= -128 && disp <= 127) {
            b(modrm(1, reg_field, 4));
            b(sib(scale_pow, idx, base));
            b((uint8_t)(int8_t)disp);
        } else {
            b(modrm(2, reg_field, 4));
            b(sib(scale_pow, idx, base));
            d32(disp);
        }
    }

    // MOV r64, [base + idx*(1<<scale_pow) + disp]
    void mov_r64_sib(uint8_t dst, uint8_t base, uint8_t idx, uint8_t scale_pow, int32_t disp = 0) {
        rex(true, dst, idx, base);
        b(0x8Bu);
        emit_sib_ea(dst, base, idx, scale_pow, disp);
    }

    // MOV [base + idx*(1<<scale_pow) + disp], r64
    void mov_sib_r64(uint8_t base, uint8_t idx, uint8_t scale_pow, int32_t disp, uint8_t src) {
        rex(true, src, idx, base);
        b(0x89u);
        emit_sib_ea(src, base, idx, scale_pow, disp);
    }

    // LEA r64, [base + idx*(1<<scale_pow) + disp]
    void lea_r64_sib(uint8_t dst, uint8_t base, uint8_t idx, uint8_t scale_pow, int32_t disp = 0) {
        rex(true, dst, idx, base);
        b(0x8Du);
        emit_sib_ea(dst, base, idx, scale_pow, disp);
    }

    // ALU r64, r64: op_rm_r = 0x01 ADD, 0x09 OR, 0x21 AND, 0x29 SUB, 0x31 XOR, 0x39 CMP
    void alu_r64_r64(uint8_t op_rm_r, uint8_t dst, uint8_t src) {
        rex(true, src, 0, dst);
        b(op_rm_r);
        b(modrm(3, src, dst));
    }

    // ALU r64, imm8: subop 0=ADD, 1=OR, 4=AND, 5=SUB, 6=XOR, 7=CMP
    void alu_r64_imm8(uint8_t subop, uint8_t dst, int8_t imm) {
        rex(true, 0, 0, dst);
        b(0x83u);
        b(modrm(3, subop, dst));
        b((uint8_t)imm);
    }

    // ALU r64, imm32
    void alu_r64_imm32(uint8_t subop, uint8_t dst, int32_t imm) {
        rex(true, 0, 0, dst);
        b(0x81u);
        b(modrm(3, subop, dst));
        d32(imm);
    }

    // CMOVcc r64, r64
    void cmovcc_r64_r64(uint8_t cc, uint8_t dst, uint8_t src) {
        rex(true, dst, 0, src);
        b(0x0Fu);
        b((uint8_t)(0x40u | (cc & 0x0Fu)));
        b(modrm(3, dst, src));
    }

    // SETcc r8
    void setcc_r8(uint8_t cc, uint8_t dst) {
        rex(false, 0, 0, dst);
        b(0x0Fu);
        b((uint8_t)(0x90u | (cc & 0x0Fu)));
        b(modrm(3, 0, dst));
    }

    // Shift/Rotate r64 by imm8: subop 0=ROL, 1=ROR, 4=SHL, 5=SHR, 7=SAR
    void shift_r64_imm8(uint8_t subop, uint8_t dst, uint8_t cnt) {
        rex(true, 0, 0, dst);
        b(0xC1u);
        b(modrm(3, subop, dst));
        b(cnt);
    }

    // IMUL r64, r64
    void imul_r64_r64(uint8_t dst, uint8_t src) {
        rex(true, dst, 0, src);
        b(0x0Fu);
        b(0xAFu);
        b(modrm(3, dst, src));
    }

    // CQO + IDIV r64
    void cqo() {
        b(0x48u);
        b(0x99u);
    }
    void idiv_r64(uint8_t src) {
        rex(true, 0, 0, src);
        b(0xF7u);
        b(modrm(3, 7, src));
    }

    // BSWAP r64 / BSF / BSR
    void bswap_r64(uint8_t dst) {
        rex(true, 0, 0, dst);
        b(0x0Fu);
        b((uint8_t)(0xC8u + (dst & 7u)));
    }
    void bsf_r64_r64(uint8_t dst, uint8_t src) {
        rex(true, dst, 0, src);
        b(0x0Fu);
        b(0xBCu);
        b(modrm(3, dst, src));
    }
    void bsr_r64_r64(uint8_t dst, uint8_t src) {
        rex(true, dst, 0, src);
        b(0x0Fu);
        b(0xBDu);
        b(modrm(3, dst, src));
    }
    void movsxd(uint8_t dst, uint8_t src) {
        rex(true, dst, 0, src);
        b(0x63u);
        b(modrm(3, dst, src));
    }

    // PUSH / POP r64
    void push_r64(uint8_t r) {
        if (r >= 8u) rex(false, 0, 0, r);
        b((uint8_t)(0x50u + (r & 7u)));
    }
    void pop_r64(uint8_t r) {
        if (r >= 8u) rex(false, 0, 0, r);
        b((uint8_t)(0x58u + (r & 7u)));
    }

    // Branches & Calls returning patch offset of disp32
    uint64_t jcc_rel32_fwd(uint8_t cc) {
        b(0x0Fu);
        b((uint8_t)(0x80u | (cc & 0x0Fu)));
        uint64_t patch = va;
        d32(0);
        return patch;
    }
    uint64_t jmp_rel32_fwd() {
        b(0xE9u);
        uint64_t patch = va;
        d32(0);
        return patch;
    }
    void patch_rel32(uint64_t patch_va, uint64_t target_va) {
        int32_t rel = (int32_t)(int64_t)(target_va - (patch_va + 4));
        vmem_write32(cpu, patch_va, (uint32_t)rel);
    }
    void jcc_rel32(uint8_t cc, uint64_t target_va) {
        uint64_t p = jcc_rel32_fwd(cc);
        patch_rel32(p, target_va);
    }
    void jmp_rel32(uint64_t target_va) {
        uint64_t p = jmp_rel32_fwd();
        patch_rel32(p, target_va);
    }
    void call_rel32(uint64_t target_va) {
        b(0xE8u);
        uint64_t p = va;
        d32(0);
        patch_rel32(p, target_va);
    }
    void ret() { b(0xC3u); }
    void rep_movsq() { b(0xF3u); b(0x48u); b(0xA5u); }
    void hlt() { b(0xF4u); }
};

// Condition code constants
constexpr uint8_t CC_L  = 0xC;
constexpr uint8_t CC_GE = 0xD;
constexpr uint8_t CC_G  = 0xF;

// Program 1: Branchless Odd-Even / Comb Sort with CMOVG/CMOVLE + SIB [rdi + rcx*8]
// Sorts 160 int64_t elements placed across a 4KiB page boundary (0x600E00..0x601300)!
static void assemble_sort(Cpu& cpu) {
    // Initialize 160 pseudo-random signed 64-bit numbers starting at VA_DATA_SORT + 0xE00
    // (elements 0..63 on page 0x600000, elements 64..159 on non-contiguous page 0x601000!)
    const uint64_t arr_va = VA_DATA_SORT + 0xDFCULL; // intentionally unaligned & cross-page!
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    for (int i = 0; i < 160; i++) {
        rng ^= rng << 13;
        rng ^= rng >> 7;
        rng ^= rng << 17;
        int64_t val = (int64_t)(rng & 0xFFFFFULL) - 524288LL;
        vmem_write64(cpu, arr_va + (uint64_t)i * 8ULL, (uint64_t)val);
    }

    X64Asm a(cpu, VA_CODE_SORT);
    // RDI = arr_va, R12 = N (160), R13 = outer i (0)
    a.mov_r64_imm64(RDI, arr_va);
    a.mov_r64_imm64(R12, 160);
    a.mov_r64_imm64(R13, 0);

    // Outer loop: for (i = 0; i < N; i++)
    uint64_t outer_lp = a.va;
    a.alu_r64_r64(0x39, R13, R12); // CMP R13, R12
    uint64_t br_outer_done = a.jcc_rel32_fwd(CC_GE);

    // Inner pass: j = (i & 1); while (j + 1 < N) { branchless compare-swap(arr[j], arr[j+1]); j += 2; }
    a.mov_r64_r64(RCX, R13);
    a.alu_r64_imm8(4, RCX, 1); // RCX = i & 1
    a.mov_r64_r64(R14, R12);
    a.alu_r64_imm8(5, R14, 1); // R14 = N - 1

    uint64_t inner_lp = a.va;
    a.alu_r64_r64(0x39, RCX, R14); // CMP RCX, N-1
    uint64_t br_inner_done = a.jcc_rel32_fwd(CC_GE);

    // R8 = arr[j], R9 = arr[j+1] using SIB scaled indexing [RDI + RCX*8 + disp]
    a.mov_r64_sib(R8, RDI, RCX, 3, 0);
    a.mov_r64_sib(R9, RDI, RCX, 3, 8);
    // Branchless min/max via CMOVG / CMOVLE:
    // R10 = min(R8, R9), R11 = max(R8, R9)
    a.mov_r64_r64(R10, R8);
    a.mov_r64_r64(R11, R9);
    a.alu_r64_r64(0x39, R8, R9);   // CMP R8, R9
    a.cmovcc_r64_r64(CC_G, R10, R9);  // if R8 > R9: R10 = R9
    a.cmovcc_r64_r64(CC_G, R11, R8);  // if R8 > R9: R11 = R8
    a.mov_sib_r64(RDI, RCX, 3, 0, R10);
    a.mov_sib_r64(RDI, RCX, 3, 8, R11);

    a.alu_r64_imm8(0, RCX, 2); // j += 2
    a.jmp_rel32(inner_lp);

    a.patch_rel32(br_inner_done, a.va);
    a.alu_r64_imm8(0, R13, 1); // i++
    a.jmp_rel32(outer_lp);

    a.patch_rel32(br_outer_done, a.va);
    // Compute weighted checksum of sorted array in RAX
    a.mov_r64_imm64(RAX, 0);
    a.mov_r64_imm64(RCX, 0);
    uint64_t sum_lp = a.va;
    a.alu_r64_r64(0x39, RCX, R12);
    uint64_t br_sum_done = a.jcc_rel32_fwd(CC_GE);
    a.mov_r64_sib(R8, RDI, RCX, 3, 0);
    a.lea_r64_sib(R9, RCX, RCX, 1, 1); // R9 = 3*RCX + 1
    a.imul_r64_r64(R8, R9);
    a.alu_r64_r64(0x01, RAX, R8);
    a.alu_r64_imm8(0, RCX, 1);
    a.jmp_rel32(sum_lp);

    a.patch_rel32(br_sum_done, a.va);
    a.hlt();
}

// Program 2: SipHash-2-4 64-bit MAC using RIP-relative constant loads + REX R8..R15 + CALL/RET
static void assemble_siphash(Cpu& cpu) {
    // Store SipHash initialization constants in .rodata at VA_CODE_SIPHASH + 0x800
    const uint64_t rodata = VA_CODE_SIPHASH + 0x800ULL;
    vmem_write64(cpu, rodata + 0,  0x736f6d6570736575ULL); // c0
    vmem_write64(cpu, rodata + 8,  0x646f72616e646f6dULL); // c1
    vmem_write64(cpu, rodata + 16, 0x6c7967656e657261ULL); // c2
    vmem_write64(cpu, rodata + 24, 0x7465646279746573ULL); // c3
    vmem_write64(cpu, rodata + 32, 0x0706050403020100ULL); // k0
    vmem_write64(cpu, rodata + 40, 0x0F0E0D0C0B0A0908ULL); // k1

    // Store 128 64-bit message blocks at VA_DATA_MSG
    uint64_t seed = 0x123456789ABCDEF0ULL;
    for (int i = 0; i < 128; i++) {
        seed = seed * 6364136223846793005ULL + 1442695040888963407ULL;
        vmem_write64(cpu, VA_DATA_MSG + (uint64_t)i * 8ULL, seed);
    }

    // Place SipRound helper subroutine at VA_CODE_SIPHASH + 0x400
    const uint64_t sipround_va = VA_CODE_SIPHASH + 0x400ULL;
    {
        X64Asm s(cpu, sipround_va);
        // State in R8=v0, R9=v1, R10=v2, R11=v3
        s.alu_r64_r64(0x01, R8, R9);   // v0 += v1
        s.shift_r64_imm8(0, R9, 13);   // v1 = rol(v1, 13)
        s.alu_r64_r64(0x31, R9, R8);   // v1 ^= v0
        s.shift_r64_imm8(0, R8, 32);   // v0 = rol(v0, 32)
        s.alu_r64_r64(0x01, R10, R11); // v2 += v3
        s.shift_r64_imm8(0, R11, 16);  // v3 = rol(v3, 16)
        s.alu_r64_r64(0x31, R11, R10); // v3 ^= v2
        s.alu_r64_r64(0x01, R8, R11);  // v0 += v3
        s.shift_r64_imm8(0, R11, 21);  // v3 = rol(v3, 21)
        s.alu_r64_r64(0x31, R11, R8);  // v3 ^= v0
        s.alu_r64_r64(0x01, R10, R9);  // v2 += v1
        s.shift_r64_imm8(0, R9, 17);   // v1 = rol(v1, 17)
        s.alu_r64_r64(0x31, R9, R10);  // v1 ^= v2
        s.shift_r64_imm8(0, R10, 32);  // v2 = rol(v2, 32)
        s.ret();
    }

    X64Asm a(cpu, VA_CODE_SIPHASH);
    // Load constants & keys via 64-bit RIP-relative addressing!
    a.mov_r64_rip(R8,  rodata + 0);
    a.mov_r64_rip(R9,  rodata + 8);
    a.mov_r64_rip(R10, rodata + 16);
    a.mov_r64_rip(R11, rodata + 24);
    a.mov_r64_rip(R12, rodata + 32); // k0
    a.mov_r64_rip(R13, rodata + 40); // k1
    a.alu_r64_r64(0x31, R8,  R12);
    a.alu_r64_r64(0x31, R9,  R13);
    a.alu_r64_r64(0x31, R10, R12);
    a.alu_r64_r64(0x31, R11, R13);

    a.mov_r64_imm64(RDI, VA_DATA_MSG);
    a.mov_r64_imm64(RCX, 0);
    a.mov_r64_imm64(R14, 128);

    uint64_t msg_lp = a.va;
    a.alu_r64_r64(0x39, RCX, R14);
    uint64_t br_done = a.jcc_rel32_fwd(CC_GE);

    a.mov_r64_sib(R15, RDI, RCX, 3, 0); // m = msg[i]
    a.alu_r64_r64(0x31, R11, R15);      // v3 ^= m
    a.call_rel32(sipround_va);
    a.call_rel32(sipround_va);
    a.alu_r64_r64(0x31, R8, R15);       // v0 ^= m

    a.alu_r64_imm8(0, RCX, 1);
    a.jmp_rel32(msg_lp);

    a.patch_rel32(br_done, a.va);
    // Finalization: v2 ^= 0xff, 4 SipRounds
    a.alu_r64_imm32(6, R10, 0xFF);
    a.call_rel32(sipround_va);
    a.call_rel32(sipround_va);
    a.call_rel32(sipround_va);
    a.call_rel32(sipround_va);

    // RAX = v0 ^ v1 ^ v2 ^ v3
    a.mov_r64_r64(RAX, R8);
    a.alu_r64_r64(0x31, RAX, R9);
    a.alu_r64_r64(0x31, RAX, R10);
    a.alu_r64_r64(0x31, RAX, R11);
    a.hlt();
}

// Program 3: Demand-Paged High-Half Canonical Space + REP MOVSQ + SIB Dot-Product + BSWAP/BSF
static void assemble_demand_paged(Cpu& cpu) {
    X64Asm a(cpu, VA_CODE_DEMAND);
    // RDI = VA_DEMAND_BASE (0xFFFF800000100000), RSI = VA_DEMAND_BASE + 0x3000 (3 pages ahead)
    // Writing 3 pages at RDI (1536 qwords = 12 KiB) and copying via REP MOVSQ to RSI (3 more pages)
    // triggers 6 real #PF Page Faults across 4-level PML4/PDPT/PD/PT!
    a.mov_r64_imm64(RDI, VA_DEMAND_BASE);
    a.mov_r64_imm64(RCX, 0);
    a.mov_r64_imm64(R12, 1536); // 3 * 512 qwords = 3 full 4KiB pages
    a.mov_r64_imm64(R8, 0x243F6A8885A308D3ULL);

    uint64_t fill_lp = a.va;
    a.alu_r64_r64(0x39, RCX, R12);
    uint64_t br_fill_done = a.jcc_rel32_fwd(CC_GE);
    // R8 = rol(R8, 7) ^ (RCX * 0x9E37)
    a.shift_r64_imm8(0, R8, 7);
    a.lea_r64_sib(R9, RCX, RCX, 3, 17); // 9*RCX + 17
    a.alu_r64_r64(0x31, R8, R9);
    a.mov_sib_r64(RDI, RCX, 3, 0, R8);  // triggers #PF on pages 0, 1, 2!
    a.alu_r64_imm8(0, RCX, 1);
    a.jmp_rel32(fill_lp);

    a.patch_rel32(br_fill_done, a.va);
    // REP MOVSQ from VA_DEMAND_BASE -> VA_DEMAND_BASE + 0x3000 (triggers #PF on pages 3, 4, 5!)
    a.mov_r64_imm64(RSI, VA_DEMAND_BASE);
    a.mov_r64_imm64(RDI, VA_DEMAND_BASE + 0x3000ULL);
    a.mov_r64_imm64(RCX, 1536);
    a.rep_movsq();

    // Strided verification & BSWAP/BSF/BSR reduction over destination pages
    a.mov_r64_imm64(RDI, VA_DEMAND_BASE + 0x3000ULL);
    a.mov_r64_imm64(RCX, 0);
    a.mov_r64_imm64(RAX, 0);
    uint64_t red_lp = a.va;
    a.alu_r64_r64(0x39, RCX, R12);
    uint64_t br_red_done = a.jcc_rel32_fwd(CC_GE);
    a.mov_r64_sib(R9, RDI, RCX, 3, 0);
    a.bswap_r64(R9);
    a.bsf_r64_r64(R10, R9);
    a.bsr_r64_r64(R11, R9);
    a.alu_r64_r64(0x01, R10, R11);
    a.alu_r64_r64(0x31, R9, R10);
    a.alu_r64_r64(0x01, RAX, R9);
    a.alu_r64_imm8(0, RCX, 1);
    a.jmp_rel32(red_lp);

    a.patch_rel32(br_red_done, a.va);
    a.hlt();
}

// Program 4: Recursive Fibonacci + 128-bit CQO/IDIV + MOVSXD + SETcc
static void assemble_recursive_arith(Cpu& cpu) {
    // Recursive fib(rdi) -> rax at VA_CODE_RECUR + 0x200
    const uint64_t fib_va = VA_CODE_RECUR + 0x200ULL;
    {
        X64Asm f(cpu, fib_va);
        // if (rdi <= 1) return rdi;
        f.alu_r64_imm8(7, RDI, 1); // CMP RDI, 1
        uint64_t br_rec = f.jcc_rel32_fwd(CC_G);
        f.mov_r64_r64(RAX, RDI);
        f.ret();

        f.patch_rel32(br_rec, f.va);
        f.push_r64(RBX);
        f.push_r64(R12);
        f.mov_r64_r64(RBX, RDI);
        f.alu_r64_imm8(5, RDI, 1);
        f.call_rel32(fib_va);
        f.mov_r64_r64(R12, RAX);
        f.mov_r64_r64(RDI, RBX);
        f.alu_r64_imm8(5, RDI, 2);
        f.call_rel32(fib_va);
        f.alu_r64_r64(0x01, RAX, R12);
        f.pop_r64(R12);
        f.pop_r64(RBX);
        f.ret();
    }

    X64Asm a(cpu, VA_CODE_RECUR);
    // Compute fib(16) = 987
    a.mov_r64_imm64(RDI, 16);
    a.call_rel32(fib_va);
    a.mov_r64_r64(R13, RAX); // R13 = 987

    // Signed division & MOVSXD + SETcc folding loop
    a.mov_r64_imm64(RCX, 1);
    a.mov_r64_imm64(R14, 128);
    a.mov_r64_imm64(R15, 0);
    uint64_t div_lp = a.va;
    a.alu_r64_r64(0x39, RCX, R14);
    uint64_t br_done = a.jcc_rel32_fwd(CC_G);

    // RAX = (RCX * -7919) + R13, divide by (RCX + 5)
    a.mov_r64_imm64(RAX, (uint64_t)-7919LL);
    a.imul_r64_r64(RAX, RCX);
    a.alu_r64_r64(0x01, RAX, R13);
    a.mov_r64_r64(R8, RCX);
    a.alu_r64_imm8(0, R8, 5);
    a.cqo();
    a.idiv_r64(R8); // RAX = quot, RDX = rem
    a.movsxd(R9, RAX);
    a.alu_r64_r64(0x39, RDX, R8);
    a.mov_r64_imm64(R10, 0);
    a.setcc_r8(CC_L, R10);
    a.alu_r64_r64(0x01, R9, RDX);
    a.alu_r64_r64(0x01, R9, R10);
    a.alu_r64_r64(0x31, R15, R9);
    a.shift_r64_imm8(0, R15, 3);

    a.alu_r64_imm8(0, RCX, 1);
    a.jmp_rel32(div_lp);

    a.patch_rel32(br_done, a.va);
    a.mov_r64_r64(RAX, R15);
    a.alu_r64_r64(0x01, RAX, R13);
    a.hlt();
}

void build_guest_programs(Cpu& cpu) {
    // Map 4 executable code pages
    mmu_map_page(cpu, VA_CODE_SORT,    mmu_alloc_frame(cpu), PTE_P | PTE_RW | PTE_US);
    mmu_map_page(cpu, VA_CODE_SIPHASH, mmu_alloc_frame(cpu), PTE_P | PTE_RW | PTE_US);
    mmu_map_page(cpu, VA_CODE_DEMAND,  mmu_alloc_frame(cpu), PTE_P | PTE_RW | PTE_US);
    mmu_map_page(cpu, VA_CODE_RECUR,   mmu_alloc_frame(cpu), PTE_P | PTE_RW | PTE_US);

    // Map 2 non-contiguous data pages for cross-page sort + 1 data page for SipHash
    uint64_t sort_p0 = mmu_alloc_frame(cpu);
    uint64_t dummy_gap = mmu_alloc_frame(cpu); // force non-contiguous physical frames!
    (void)dummy_gap;
    uint64_t sort_p1 = mmu_alloc_frame(cpu);
    mmu_map_page(cpu, VA_DATA_SORT,          sort_p0, PTE_P | PTE_RW | PTE_US | PTE_NX);
    mmu_map_page(cpu, VA_DATA_SORT + 0x1000, sort_p1, PTE_P | PTE_RW | PTE_US | PTE_NX);
    mmu_map_page(cpu, VA_DATA_MSG,           mmu_alloc_frame(cpu), PTE_P | PTE_RW | PTE_US | PTE_NX);

    // Map 2 stack pages at high canonical user space
    mmu_map_page(cpu, VA_STACK_BASE,          mmu_alloc_frame(cpu), PTE_P | PTE_RW | PTE_US | PTE_NX);
    mmu_map_page(cpu, VA_STACK_BASE + 0x1000, mmu_alloc_frame(cpu), PTE_P | PTE_RW | PTE_US | PTE_NX);

    // Note: VA_DEMAND_BASE..VA_DEMAND_LIMIT intentionally NOT mapped yet!
    // Program 3 triggers real #PF demand-paging across 4-level PML4/PDPT/PD/PT!
    cpu.demand_va_base = VA_DEMAND_BASE;
    cpu.demand_va_limit = VA_DEMAND_LIMIT;

    assemble_sort(cpu);
    assemble_siphash(cpu);
    assemble_demand_paged(cpu);
    assemble_recursive_arith(cpu);

    // Flush TLB after assembly so execution walks 4-level page tables fresh!
    mmu_flush_tlb(cpu);
    cpu.tlb_hits = 0;
    cpu.tlb_misses = 0;
    cpu.page_walks = 0;
}

} // namespace x64
