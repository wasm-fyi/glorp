#include "m68k.h"

typedef struct {
    M68K    *cpu;
    uint32_t addr;
} Asm68k;

static void w16(Asm68k *a, uint16_t v) {
    if (a->addr >= M68K_ROM_BASE && a->addr + 1u < M68K_ROM_BASE + M68K_ROM_SIZE) {
        uint32_t off = a->addr - M68K_ROM_BASE;
        a->cpu->rom[off]      = (uint8_t)(v >> 8);
        a->cpu->rom[off + 1u] = (uint8_t)(v & 0xFFu);
    } else {
        m68k_write16(a->cpu, a->addr, v);
    }
    a->addr += 2u;
}

static void w32(Asm68k *a, uint32_t v) {
    w16(a, (uint16_t)(v >> 16));
    w16(a, (uint16_t)(v & 0xFFFFu));
}

static void patch_rel16(Asm68k *a, uint32_t disp_addr, uint32_t target) {
    int16_t rel = (int16_t)((int32_t)target - (int32_t)disp_addr);
    if (disp_addr >= M68K_ROM_BASE) {
        uint32_t off = disp_addr - M68K_ROM_BASE;
        a->cpu->rom[off]      = (uint8_t)((uint16_t)rel >> 8);
        a->cpu->rom[off + 1u] = (uint8_t)((uint16_t)rel & 0xFFu);
    } else {
        m68k_write16(a->cpu, disp_addr, (uint16_t)rel);
    }
}

static uint32_t prng_next(uint32_t *s) {
    uint32_t x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

// Assemble a full MC68000 supervisor + user-mode software suite into ROM & RAM:
//   - Vector table (0x000000): Reset SSP/PC, Zero-Div, Line-A (vec 10), Line-F (vec 11), TRAP #0/#1
//   - Supervisor boot @ 0xF00000: sets USP = 0x040000, drops into User mode via RTE!
//   - User program @ 0xF00100:
//       1) Multi-precision 8-byte (16-digit) packed BCD ledger using ABCD/SBCD/NBCD in DBRA loops
//       2) Callee-save MOVEM.L + LINK/UNLK DSP filter + MULS/DIVS + shifts + bit ops
//       3) Line-A (0xA001, 0xA002) & Line-F (0xF201) traps triggering User->Supervisor stack switch & RTE
//       4) Recursive Merge/Partition Sort with LINK/UNLK + MOVEM.L over 256 32-bit integers
//       5) TRAP #0 -> Supervisor halt via STOP #$2700
void m68k_load_program(M68K *cpu, uint32_t seed) {
    uint32_t rng = seed ? seed : 0x68000ACEu;

    // -------------------------------------------------------------------------
    // 1. Seed deterministic RAM datasets:
    //    - 0x010000: 256 x 8-byte packed BCD ledger balances (A)
    //    - 0x011000: 256 x 8-byte packed BCD ledger deltas (B)
    //    - 0x020000: 512 x 32-bit signed integers for DSP & Sort
    // -------------------------------------------------------------------------
    for (uint32_t i = 0; i < 256u * 8u; i++) {
        uint32_t r1 = prng_next(&rng);
        uint32_t r2 = prng_next(&rng);
        uint8_t bcd1 = (uint8_t)(((r1 % 10u) << 4) | ((r1 >> 8) % 10u));
        uint8_t bcd2 = (uint8_t)(((r2 % 10u) << 4) | ((r2 >> 8) % 10u));
        m68k_write8(cpu, 0x010000u + i, bcd1);
        m68k_write8(cpu, 0x011000u + i, bcd2);
    }
    for (uint32_t i = 0; i < 512u; i++) {
        int32_t v = (int32_t)(prng_next(&rng) ^ (i * 0x9E3779B9u));
        m68k_write32(cpu, 0x020000u + i * 4u, (uint32_t)v);
    }

    // -------------------------------------------------------------------------
    // 2. Assemble ROM routines (0xF00000 .. )
    // -------------------------------------------------------------------------
    Asm68k a = { cpu, M68K_ROM_BASE };

    // ---- Supervisor Boot @ 0xF00000 ----
    uint32_t boot_pc = a.addr;
    // MOVEA.L #$040000, A0 ; MOVE A0, USP (0x4E60)
    w16(&a, 0x207Cu); w32(&a, 0x00040000u);
    w16(&a, 0x4E60u); // MOVE A0, USP
    // Push User-mode RTE frame onto SSP: PC = 0xF00200, SR = 0x0000 (User mode!)
    w16(&a, 0x2F3Cu); w32(&a, 0x00F00200u); // MOVE.L #$00F00200, -(SP)
    w16(&a, 0x3F3Cu); w16(&a, 0x0000u);     // MOVE.W #$0000, -(SP)
    w16(&a, 0x4E73u);                        // RTE -> switches SSP->USP & enters User Mode!

    // ---- Line-A Exception Handler @ 0xF00040 (Mac Toolbox style trap!) ----
    a.addr = M68K_ROM_BASE + 0x0040u;
    uint32_t vec_linea = a.addr;
    // Stacked exception frame on SSP: (0,SP)=SR.W, (2,SP)=PC.L pointing to 0xAxxx opcode!
    // Save A0/D2 on SSP: MOVEM.L D2/A0, -(SP) -> mask rev: D2=bit13(0x2000), A0=bit7(0x0080) = 0x2080
    w16(&a, 0x48E7u); w16(&a, 0x2080u);
    // MOVEA.L (10, SP), A0  (2 bytes SR + 8 bytes saved D2/A0 = offset 10)
    w16(&a, 0x206Fu); w16(&a, 10u);
    // MOVE.W (A0)+, D2  (read exact 0xAxxx trap word, advance A0 past it)
    w16(&a, 0x3418u);
    // MOVE.L A0, (10, SP)  (write updated return PC back to exception frame!)
    w16(&a, 0x2F48u); w16(&a, 10u);
    // Mix D0 & D1 using trap selector D2:
    //   EOR.W D2, D0 (0xB540); ROL.L #5, D0 (0xEB98); ADD.L D1, D0 (0xD081); SWAP D0 (0x4840); EOR.L D0, D1 (0xB181)
    w16(&a, 0xB540u);
    w16(&a, 0xEB98u); // ROL.L #5, D0 (1110 101 1 10 0 11 000)
    w16(&a, 0xD081u); // ADD.L D1, D0
    w16(&a, 0x4840u); // SWAP D0
    w16(&a, 0xB181u); // EOR.L D0, D1
    // Increment supervisor Line-A counter at RAM[0x000800] (ADDQ.L #1, ($0800).W)
    w16(&a, 0x52B8u); w16(&a, 0x0800u);
    // Restore D2/A0: MOVEM.L (SP)+, D2/A0 -> normal mask: D2=bit2(0x0004), A0=bit8(0x0100) = 0x0104
    w16(&a, 0x4CDFu); w16(&a, 0x0104u);
    w16(&a, 0x4E73u); // RTE -> returns to User Mode (SSP->USP)!

    // ---- Line-F Exception Handler @ 0xF000A0 (Coprocessor 16.16 fixed-point MAC trap!) ----
    a.addr = M68K_ROM_BASE + 0x00A0u;
    uint32_t vec_linef = a.addr;
    // Save D2-D3/A0: rev mask D2(13)|D3(12)|A0(7) = 0x3080 (12 bytes pushed -> frame PC at 14,SP)
    w16(&a, 0x48E7u); w16(&a, 0x3080u);
    w16(&a, 0x206Fu); w16(&a, 14u); // MOVEA.L (14, SP), A0
    w16(&a, 0x3418u);               // MOVE.W (A0)+, D2
    w16(&a, 0x2F48u); w16(&a, 14u); // MOVE.L A0, (14, SP)
    // Compute fixed-point MAC: D3 = (int16)D0 * (int16)D1; ASR.L #4, D3; ADD.L D3, D4; EOR.W D2, D4
    w16(&a, 0x2600u); // MOVE.L D0, D3
    w16(&a, 0xC7C1u); // MULS.W D1, D3 (1100 011 111 000 001)
    w16(&a, 0xE883u); // ASR.L #4, D3 (1110 100 0 10 0 00 011)
    w16(&a, 0xD883u); // ADD.L D3, D4
    w16(&a, 0xB544u); // EOR.W D2, D4
    // Increment supervisor Line-F counter at RAM[0x000804]
    w16(&a, 0x52B8u); w16(&a, 0x0804u);
    // Restore D2-D3/A0: normal mask D2(2)|D3(3)|A0(8) = 0x010C
    w16(&a, 0x4CDFu); w16(&a, 0x010Cu);
    w16(&a, 0x4E73u); // RTE

    // ---- TRAP #0 Handler @ 0xF00100 (Clean Supervisor Halt) ----
    a.addr = M68K_ROM_BASE + 0x0100u;
    uint32_t vec_trap0 = a.addr;
    // Save final USP into RAM[0x000810] via MOVE USP, A0 (0x4E68)
    w16(&a, 0x4E68u);               // MOVE USP, A0
    w16(&a, 0x21C8u); w16(&a, 0x0810u); // MOVE.L A0, ($0810).W
    w16(&a, 0x21CFu); w16(&a, 0x0814u); // MOVE.L SSP(A7), ($0814).W
    w16(&a, 0x4E72u); w16(&a, 0x2700u); // STOP #$2700

    // ---- TRAP #1 Handler @ 0xF00120 (Syscall: Supervisor state fold + return) ----
    a.addr = M68K_ROM_BASE + 0x0120u;
    uint32_t vec_trap1 = a.addr;
    w16(&a, 0x52B8u); w16(&a, 0x0808u); // ADDQ.L #1, ($0808).W
    w16(&a, 0xE798u);                   // ROL.L #3, D0
    w16(&a, 0xD085u);                   // ADD.L D5, D0
    w16(&a, 0x4E73u);                   // RTE

    // ---- Zero-Divide Handler @ 0xF00140 ----
    a.addr = M68K_ROM_BASE + 0x0140u;
    uint32_t vec_div0 = a.addr;
    w16(&a, 0x52B8u); w16(&a, 0x080Cu); // ADDQ.L #1, ($080C).W
    w16(&a, 0x707Fu);                   // MOVEQ #$7F, D0
    w16(&a, 0x4E73u);                   // RTE

    // -------------------------------------------------------------------------
    // 3. User-Mode Main Workload @ 0xF00200
    // -------------------------------------------------------------------------
    a.addr = M68K_ROM_BASE + 0x0200u;

    // ==== Stage 1: Multi-Precision 16-Digit Packed BCD Ledger (ABCD / SBCD / NBCD) ====
    // Runs 24 rounds across 256 x 8-byte packed BCD balances in RAM[0x010000] += / -= RAM[0x011000]
    w16(&a, 0x3E3Cu); w16(&a, 23u); // MOVE.W #23, D7 (24 rounds via DBRA)
    uint32_t bcd_round_lbl = a.addr;
    w16(&a, 0x207Cu); w32(&a, 0x010000u); // MOVEA.L #$010000, A0 (balances)
    w16(&a, 0x227Cu); w32(&a, 0x011000u); // MOVEA.L #$011000, A1 (deltas)
    w16(&a, 0x3C3Cu); w16(&a, 255u);      // MOVE.W #255, D6 (256 accounts)

    uint32_t bcd_acct_lbl = a.addr;
    // Point A2 = A0 + 8, A3 = A1 + 8 for least-significant-byte-first pre-decrement BCD!
    w16(&a, 0x45E8u); w16(&a, 8u); // LEA (8, A0), A2
    w16(&a, 0x47E9u); w16(&a, 8u); // LEA (8, A1), A3
    // Clear X flag, set Z flag (MOVE #$04, CCR -> 0x44FC, 0x0004)
    w16(&a, 0x44FCu); w16(&a, 0x0004u);
    // Test bit 0 of D6: even accounts do ABCD, odd accounts do SBCD!
    w16(&a, 0x0806u); w16(&a, 0u); // BTST #0, D6
    w16(&a, 0x6600u); uint32_t patch_sbcd = a.addr; w16(&a, 0); // BNE.W do_sbcd

    // 8-byte ABCD loop: ABCD -(A3), -(A2) (1100 010 1 0000 1 011 = 0xC50B)
    w16(&a, 0x7A07u); // MOVEQ #7, D5
    uint32_t abcd_loop = a.addr;
    w16(&a, 0xC50Bu); // ABCD -(A3), -(A2)
    w16(&a, 0x51CDu); w16(&a, (uint16_t)(int16_t)((int32_t)abcd_loop - (int32_t)a.addr)); // DBRA D5, abcd_loop
    w16(&a, 0x6000u); uint32_t patch_bcd_next = a.addr; w16(&a, 0); // BRA.W bcd_next

    // 8-byte SBCD loop + NBCD on LSB: SBCD -(A3), -(A2) (1000 010 1 0000 1 011 = 0x850B)
    patch_rel16(&a, patch_sbcd, a.addr);
    w16(&a, 0x7A07u); // MOVEQ #7, D5
    uint32_t sbcd_loop = a.addr;
    w16(&a, 0x850Bu); // SBCD -(A3), -(A2)
    w16(&a, 0x51CDu); w16(&a, (uint16_t)(int16_t)((int32_t)sbcd_loop - (int32_t)a.addr)); // DBRA D5, sbcd_loop
    // NBCD (7, A0) on every 8th account: 0x4828, 0x0007
    w16(&a, 0x4828u); w16(&a, 7u);

    patch_rel16(&a, patch_bcd_next, a.addr);
    // Advance A0 += 8, A1 += 8
    w16(&a, 0x5088u); // ADDQ.L #8, A0 (0101 000 0 10 001 000)
    w16(&a, 0x5089u); // ADDQ.L #8, A1
    w16(&a, 0x51CEu); w16(&a, (uint16_t)(int16_t)((int32_t)bcd_acct_lbl - (int32_t)a.addr)); // DBRA D6, bcd_acct_lbl
    w16(&a, 0x51CFu); w16(&a, (uint16_t)(int16_t)((int32_t)bcd_round_lbl - (int32_t)a.addr)); // DBRA D7, bcd_round_lbl

    // ==== Stage 2: DSP Filter + Line-A/Line-F Traps + MOVEM.L + LINK/UNLK ====
    // Call subroutine `dsp_stage` @ 0xF00500 across 12 passes of 256 elements (3072 iterations,
    // invoking Line-A 0xA001, Line-F 0xF201, and MOVEM.L register-list saves/restores!)
    w16(&a, 0x7800u); // MOVEQ #0, D4 (Line-F MAC accumulator)
    w16(&a, 0x7A13u); // MOVEQ #$13, D5
    w16(&a, 0x3E3Cu); w16(&a, 11u); // MOVE.W #11, D7 (12 passes)
    uint32_t dsp_pass_lbl = a.addr;
    w16(&a, 0x4EB9u); w32(&a, M68K_ROM_BASE + 0x0500u); // JSR dsp_stage
    // Trigger TRAP #1 syscall once per pass
    w16(&a, 0x4E41u); // TRAP #1
    w16(&a, 0x51CFu); w16(&a, (uint16_t)(int16_t)((int32_t)dsp_pass_lbl - (int32_t)a.addr)); // DBRA D7, dsp_pass_lbl

    // Save Stage 2 results D0/D1/D4 into RAM[0x000820..0x000828]
    w16(&a, 0x21C0u); w16(&a, 0x0820u);
    w16(&a, 0x21C1u); w16(&a, 0x0824u);
    w16(&a, 0x21C4u); w16(&a, 0x0828u);

    // ==== Stage 3: Recursive Quicksort with LINK/UNLK + MOVEM.L over 512 x 32-bit ints ====
    // Call qsort(A0 = 0x020000, D0 = 0, D1 = 511) @ 0xF00600
    w16(&a, 0x207Cu); w32(&a, 0x020000u); // MOVEA.L #$020000, A0
    w16(&a, 0x7000u);                      // MOVEQ #0, D0 (lo = 0)
    w16(&a, 0x223Cu); w32(&a, 511u);       // MOVE.L #511, D1 (hi = 511)
    w16(&a, 0x4EB9u); w32(&a, M68K_ROM_BASE + 0x0600u); // JSR qsort

    // Trigger one deliberate Zero-Divide exception to exercise Vector 5!
    w16(&a, 0x7200u); // MOVEQ #0, D1
    w16(&a, 0x80C1u); // DIVU.W D1, D0 -> Vector 5!

    // Clean halt via TRAP #0!
    w16(&a, 0x4E40u); // TRAP #0

    // -------------------------------------------------------------------------
    // 4. Subroutine: dsp_stage @ 0xF00500
    //    Uses LINK A6,#-16, MOVEM.L D2-D3/D6-D7/A2-A5,-(SP), Line-A, Line-F, MULS, DIVS, ROXL
    // -------------------------------------------------------------------------
    a.addr = M68K_ROM_BASE + 0x0500u;
    w16(&a, 0x4E56u); w16(&a, 0xFFF0u); // LINK A6, #-16
    // MOVEM.L D2-D3/D6-D7/A2-A5, -(SP)
    // Reversed mask: D2(13)|D3(12)|D6(9)|D7(8)|A2(5)|A3(4)|A4(3)|A5(2) = 0x333C
    w16(&a, 0x48E7u); w16(&a, 0x333Cu);

    w16(&a, 0x247Cu); w32(&a, 0x020000u); // MOVEA.L #$020000, A2 (input)
    w16(&a, 0x267Cu); w32(&a, 0x028000u); // MOVEA.L #$028000, A3 (output)
    w16(&a, 0x3C3Cu); w16(&a, 255u);      // MOVE.W #255, D6 (256 samples)
    w16(&a, 0x705Au);                      // MOVEQ #$5A, D0
    w16(&a, 0x723Cu);                      // MOVEQ #$3C, D1

    uint32_t dsp_loop = a.addr;
    // D2 = (A2)+, D3 = (A2)+
    w16(&a, 0x241Au); // MOVE.L (A2)+, D2
    w16(&a, 0x261Au); // MOVE.L (A2)+, D3
    // ADD.L D2, D0; EOR.L D3, D1
    w16(&a, 0xD082u);
    w16(&a, 0xB781u); // EOR.L D3, D1 (1011 011 110 000 001)
    // ROXL.L #3, D2 (1110 011 1 10 0 10 010 = 0xE792); ASR.L #2, D3 (1110 010 0 10 0 00 011 = 0xE483)
    w16(&a, 0xE792u);
    w16(&a, 0xE483u);
    // Invoke Line-A trap (0xA001) every sample! (USP -> SSP -> handler -> RTE -> USP)
    w16(&a, 0xA001u);
    // Invoke Line-F coprocessor MAC trap (0xF201) every sample!
    w16(&a, 0xF201u);
    // Store mixed output to (A3)+ and frame local (-4,A6)
    w16(&a, 0x2D40u); w16(&a, 0xFFFCu); // MOVE.L D0, (-4, A6)
    w16(&a, 0x26C0u);                   // MOVE.L D0, (A3)+
    w16(&a, 0x26C4u);                   // MOVE.L D4, (A3)+
    // Safe DIVS.W #37, D2: ORI.W #$0001, D2; MOVE.W #37, D3; DIVS.W D3, D2 (on low 16 bits via EXT.L)
    w16(&a, 0x48C2u);                   // EXT.L D2
    w16(&a, 0x363Cu); w16(&a, 37u);     // MOVE.W #37, D3
    w16(&a, 0x85C3u);                   // DIVS.W D3, D2
    w16(&a, 0xD082u);                   // ADD.L D2, D0
    w16(&a, 0x51CEu); w16(&a, (uint16_t)(int16_t)((int32_t)dsp_loop - (int32_t)a.addr)); // DBRA D6, dsp_loop

    // Restore MOVEM.L (SP)+, D2-D3/D6-D7/A2-A5 -> normal mask: D2(2)|D3(3)|D6(6)|D7(7)|A2(10)|A3(11)|A4(12)|A5(13) = 0x3CCC
    w16(&a, 0x4CDFu); w16(&a, 0x3CCCu);
    w16(&a, 0x4E5Eu); // UNLK A6
    w16(&a, 0x4E75u); // RTS

    // -------------------------------------------------------------------------
    // 5. Subroutine: qsort(A0=base, D0=lo, D1=hi) @ 0xF00600
    //    Classic recursive Hoare partition quicksort using LINK/UNLK + MOVEM.L
    //    and indexed (d8, An, Xn.L) addressing!
    // -------------------------------------------------------------------------
    a.addr = M68K_ROM_BASE + 0x0600u;
    uint32_t qsort_pc = a.addr;
    // If lo >= hi: return immediately! CMP.L D1, D0 (0xB081); BGE.W ret
    w16(&a, 0xB081u);
    w16(&a, 0x6C00u); uint32_t patch_qret = a.addr; w16(&a, 0);

    w16(&a, 0x4E56u); w16(&a, 0xFFF8u); // LINK A6, #-8
    // MOVEM.L D2-D7, -(SP) -> rev mask D2(13)..D7(8) = 0x3F00
    w16(&a, 0x48E7u); w16(&a, 0x3F00u);

    // D2 = i = lo, D3 = j = hi
    w16(&a, 0x2400u); // MOVE.L D0, D2
    w16(&a, 0x2601u); // MOVE.L D1, D3
    // pivot D4 = A0[((lo + hi) >> 1) * 4]:
    //   D5 = D0 + D1; ASR.L #1, D5; LSL.L #2, D5; MOVE.L (0, A0, D5.L), D4
    w16(&a, 0x2A00u); // MOVE.L D0, D5
    w16(&a, 0xDA81u); // ADD.L D1, D5
    w16(&a, 0xE285u); // ASR.L #1, D5
    w16(&a, 0xE58Du); // LSL.L #2, D5
    w16(&a, 0x2830u); w16(&a, 0x5800u); // MOVE.L (0, A0, D5.L), D4 (brief ext: D5=5<<12, L=0x0800, disp=0)

    uint32_t part_loop = a.addr;
    // while (A0[i] < pivot) i++
    uint32_t inc_i = a.addr;
    w16(&a, 0x2A02u); // MOVE.L D2, D5
    w16(&a, 0xE58Du); // LSL.L #2, D5
    w16(&a, 0x2C30u); w16(&a, 0x5800u); // MOVE.L (0, A0, D5.L), D6
    w16(&a, 0xBC84u); // CMP.L D4, D6
    w16(&a, 0x6C06u); // BGE.S +6 (skip ADDQ.L(2) + BRA.W(4))
    w16(&a, 0x5282u); // ADDQ.L #1, D2
    w16(&a, 0x6000u); w16(&a, (uint16_t)(int16_t)((int32_t)inc_i - (int32_t)a.addr));

    // while (A0[j] > pivot) j--
    uint32_t dec_j = a.addr;
    w16(&a, 0x2E03u); // MOVE.L D3, D7
    w16(&a, 0xE58Fu); // LSL.L #2, D7
    w16(&a, 0x2C30u); w16(&a, 0x7800u); // MOVE.L (0, A0, D7.L), D6
    w16(&a, 0xBC84u); // CMP.L D4, D6
    w16(&a, 0x6F06u); // BLE.S +6 (skip SUBQ.L(2) + BRA.W(4))
    w16(&a, 0x5383u); // SUBQ.L #1, D3
    w16(&a, 0x6000u); w16(&a, (uint16_t)(int16_t)((int32_t)dec_j - (int32_t)a.addr));

    // if (i <= j): swap A0[i], A0[j]; i++; j--
    w16(&a, 0xB483u); // CMP.L D3, D2 (D2 - D3)
    w16(&a, 0x6E00u); uint32_t patch_part_done = a.addr; w16(&a, 0); // BGT.W part_done

    // D5 = i*4, D7 = j*4 (already computed above!)
    w16(&a, 0x2C30u); w16(&a, 0x5800u); // MOVE.L (0, A0, D5.L), D6  (tmp = A0[i])
    w16(&a, 0x21B0u); w16(&a, 0x7800u); w16(&a, 0x5800u); // MOVE.L (0,A0,D7.L), (0,A0,D5.L)
    w16(&a, 0x2186u); w16(&a, 0x7800u); // MOVE.L D6, (0, A0, D7.L)
    w16(&a, 0x5282u); // ADDQ.L #1, D2
    w16(&a, 0x5383u); // SUBQ.L #1, D3
    // if (i <= j) continue part_loop
    w16(&a, 0xB483u);
    w16(&a, 0x6F00u); w16(&a, (uint16_t)(int16_t)((int32_t)part_loop - (int32_t)a.addr));

    patch_rel16(&a, patch_part_done, a.addr);
    // Save original hi (D1) in (-4,A6)
    w16(&a, 0x2D41u); w16(&a, 0xFFFCu); // MOVE.L D1, (-4, A6)
    // Recurse left: if (lo < j) qsort(A0, D0=lo, D1=j)
    w16(&a, 0xB083u); // CMP.L D3, D0
    w16(&a, 0x6C08u); // BGE.S +8 (skip MOVE.L + JSR)
    w16(&a, 0x2203u); // MOVE.L D3, D1
    w16(&a, 0x4EB9u); w32(&a, qsort_pc); // JSR qsort

    // Recurse right: D1 = saved hi (-4,A6); if (i < hi) qsort(A0, D0=i, D1=hi)
    w16(&a, 0x222Eu); w16(&a, 0xFFFCu); // MOVE.L (-4, A6), D1
    w16(&a, 0xB481u); // CMP.L D1, D2
    w16(&a, 0x6C08u); // BGE.S +8
    w16(&a, 0x2002u); // MOVE.L D2, D0
    w16(&a, 0x4EB9u); w32(&a, qsort_pc); // JSR qsort

    // Epilogue: MOVEM.L (SP)+, D2-D7 -> normal mask D2(2)..D7(7) = 0x00FC
    w16(&a, 0x4CDFu); w16(&a, 0x00FCu);
    w16(&a, 0x4E5Eu); // UNLK A6
    patch_rel16(&a, patch_qret, a.addr);
    w16(&a, 0x4E75u); // RTS

    // -------------------------------------------------------------------------
    // 6. Populate MC68000 Exception Vector Table in RAM[0x000000..0x000100]
    // -------------------------------------------------------------------------
    m68k_write32(cpu, 0u * 4u, 0x00050000u);       // Vector 0: Initial SSP
    m68k_write32(cpu, 1u * 4u, boot_pc);           // Vector 1: Initial PC
    m68k_write32(cpu, VEC_ZERO_DIV * 4u, vec_div0);
    m68k_write32(cpu, VEC_LINE_A * 4u, vec_linea);
    m68k_write32(cpu, VEC_LINE_F * 4u, vec_linef);
    m68k_write32(cpu, (VEC_TRAP_BASE + 0u) * 4u, vec_trap0);
    m68k_write32(cpu, (VEC_TRAP_BASE + 1u) * 4u, vec_trap1);

    // Hardware Reset: load SSP from vector 0, PC from vector 1
    cpu->a[7] = m68k_read32(cpu, 0u);
    cpu->ssp  = cpu->a[7];
    cpu->pc   = m68k_read32(cpu, 4u);
}
