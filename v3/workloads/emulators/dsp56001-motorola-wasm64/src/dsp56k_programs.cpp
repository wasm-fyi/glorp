#include "dsp56k.hpp"

namespace dsp56k {

namespace {

// Instruction assembler helpers matching Dsp56001::step() / execParallelMove() / execControlOp()
constexpr uint32_t PM_NONE = 0x0000u;

constexpr uint32_t pmDualXYRead(uint8_t rx, bool rx_n, uint8_t dx, uint8_t ry_idx4, bool ry_n, uint8_t dy) {
    return (0x1u << 12) |
           (rx_n ? (1u << 11) : 0u) |
           ((rx & 3u) << 9) |
           ((dx & 3u) << 7) |
           (ry_n ? (1u << 6) : 0u) |
           (((ry_idx4 - 4u) & 3u) << 4) |
           ((dy & 3u) << 2);
}

constexpr uint32_t pmXMem(bool read, uint8_t ea_mode, uint8_t ridx, uint8_t reg_id) {
    return (0x2u << 12) | (read ? (1u << 11) : 0u) | ((ea_mode & 7u) << 8) | ((ridx & 7u) << 5) | (reg_id & 0x1Fu);
}

constexpr uint32_t pmYMem(bool read, uint8_t ea_mode, uint8_t ridx, uint8_t reg_id) {
    return (0x3u << 12) | (read ? (1u << 11) : 0u) | ((ea_mode & 7u) << 8) | ((ridx & 7u) << 5) | (reg_id & 0x1Fu);
}

constexpr uint32_t pmRegMove(uint8_t src, uint8_t dst) {
    return (0x4u << 12) | ((src & 0x3Fu) << 6) | (dst & 0x3Fu);
}

constexpr uint32_t insnAlu(uint32_t pm, uint8_t alu_op) {
    // Ensure top nibble is >= 0x2 if pm==0 (use class 0x4 self-NOP move or explicit pm)
    uint32_t p = (pm == 0) ? pmRegMove(REG_X0, REG_X0) : pm;
    return (p << 8) | alu_op;
}

constexpr uint32_t OP_HALT = 0x000001u;
constexpr uint32_t opRep(uint16_t count) { return 0x010000u | (count & 0x0FFFu); }
constexpr uint32_t opDo(uint16_t count)  { return 0x020000u | (count & 0x0FFFu); }
constexpr uint32_t opLua(uint8_t dst_r, uint8_t src_r, int8_t disp) {
    return 0x140000u | ((dst_r & 7u) << 12) | ((src_r & 7u) << 8) | (static_cast<uint8_t>(disp));
}

// ALU opcodes
constexpr uint8_t ALU_NOP    = 0x00u;
constexpr uint8_t ALU_CLR_A  = 0x13u;
constexpr uint8_t ALU_RND_A  = 0x14u;
constexpr uint8_t ALU_ASL_A  = 0x20u;
constexpr uint8_t ALU_ASR_A  = 0x21u;
constexpr uint8_t ALU_MPY_X0Y0_A  = 0x80u;
constexpr uint8_t ALU_MAC_X0Y0_A  = 0x84u;
constexpr uint8_t ALU_MACR_X0Y0_A = 0x85u;
constexpr uint8_t ALU_MACN_X1Y1_A = 0xF4u; // -X1*Y1 + A
constexpr uint8_t ALU_MAC_X1Y1_A  = 0xB4u;

// Parallel selector indices for pmDualXYRead: 0=X0,1=X1,2=A,3=B and 0=Y0,1=Y1,2=A,3=B
constexpr uint8_t D_X0 = 0, D_X1 = 1, D_Y0 = 0, D_Y1 = 1;

} // namespace

// Program 1: 32-tap FIR low-pass filter using modulo circular buffer (M0=31, M4=31)
void loadAndRunFirProgram(Dsp56001& dsp, const int32_t* input_pcm, uint32_t len, uint32_t* out_x_off, uint32_t* out_len) {
    dsp.reset();

    static constexpr uint16_t FIR_TAPS = 32;
    static constexpr uint16_t X_RING_BASE = 0x0100;
    static constexpr uint16_t X_IN_BASE   = 0x0200;
    static constexpr uint16_t X_OUT_BASE  = 0x0400;
    static constexpr uint16_t Y_COEFF_BASE = 0x0100;

    if (len > 512) len = 512;
    *out_x_off = X_OUT_BASE;
    *out_len = len;

    // Populate windowed-sinc Q1.23 FIR coefficients in Y:$0100..$011F
    static constexpr int32_t fir_coeffs[32] = {
        -12400, -18900, -14200,  11500,  58200, 114500, 152000, 139000,
         58000, -96000, -289000, -445000, -478000, -304000, 118000, 745000,
       1440000, 2020000, 2320000, 2320000, 2020000, 1440000, 745000, 118000,
       -304000, -478000, -445000, -289000, -96000,  58000, 139000, 152000,
    };
    for (uint16_t t = 0; t < FIR_TAPS; t++) {
        dsp.y_mem[Y_COEFF_BASE + t] = static_cast<uint32_t>(fir_coeffs[t]) & WORD24_MASK;
    }
    for (uint32_t i = 0; i < len; i++) {
        dsp.x_mem[X_IN_BASE + i] = static_cast<uint32_t>(input_pcm[i]) & WORD24_MASK;
    }

    // Configure AGU pointers & modulo modifiers
    dsp.r[0] = X_RING_BASE; dsp.m[0] = FIR_TAPS - 1; dsp.n[0] = 1; // Circular state ring
    dsp.r[4] = Y_COEFF_BASE; dsp.m[4] = FIR_TAPS - 1; dsp.n[4] = 1; // Circular coeff ring
    dsp.r[1] = X_IN_BASE;   dsp.m[1] = 0xFFFF;       dsp.n[1] = 1; // Input stream
    dsp.r[2] = X_OUT_BASE;  dsp.m[2] = 0xFFFF;       dsp.n[2] = 1; // Output stream

    // Assemble 24-bit DSP56001 P-memory program
    uint16_t p = 0;
    uint16_t loop_start = p;
    dsp.p_mem[p++] = opDo(static_cast<uint16_t>(len));
    uint16_t la_patch_idx = p++;

    // Body:
    // 1. Read next input sample X:(R1)+ -> X0
    dsp.p_mem[p++] = insnAlu(pmXMem(true, 3, 1, REG_X0), ALU_NOP);
    // 2. Write X0 into circular ring X:(R0)+, clear A
    dsp.p_mem[p++] = insnAlu(pmXMem(false, 3, 0, REG_X0), ALU_CLR_A);
    // 3. Pre-load X:(R0)+ -> X0 and Y:(R4)+ -> Y0
    dsp.p_mem[p++] = insnAlu(pmDualXYRead(0, false, D_X0, 4, false, D_Y0), ALU_NOP);
    // 4. REP #31: MAC X0,Y0,A  X:(R0)+,X0  Y:(R4)+,Y0
    dsp.p_mem[p++] = opRep(FIR_TAPS - 1);
    dsp.p_mem[p++] = insnAlu(pmDualXYRead(0, false, D_X0, 4, false, D_Y0), ALU_MAC_X0Y0_A);
    // 5. Final tap with convergent rounding: MACR X0,Y0,A
    dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_MACR_X0Y0_A);
    // 6. Store limited 24-bit A -> X:(R2)+ and decrement R0 by 1 so newest sample stays head
    dsp.p_mem[p++] = insnAlu(pmXMem(false, 3, 2, REG_A), ALU_NOP);
    uint16_t loop_end = p;
    dsp.p_mem[p++] = opLua(0, 0, -1); // R0 = (R0 - 1) mod 32

    dsp.p_mem[la_patch_idx] = loop_end;
    dsp.p_mem[p++] = OP_HALT;
    (void)loop_start;

    dsp.run(200000);
}

// Program 2: Direct-Form I Biquad IIR Cascade (5-tap MAC per sample with parallel X/Y state shifts)
void loadAndRunBiquadProgram(Dsp56001& dsp, const int32_t* input_pcm, uint32_t len, uint32_t* out_y_off) {
    dsp.reset();
    static constexpr uint16_t X_IN_BASE  = 0x0100;
    static constexpr uint16_t Y_OUT_BASE = 0x0200;
    static constexpr uint16_t X_STATE    = 0x0010; // [x(n-1), x(n-2), y(n-1), y(n-2)]
    static constexpr uint16_t Y_COEFF    = 0x0010; // [b0/2, b1/2, b2/2, -a1/2, -a2/2]

    if (len > 256) len = 256;
    *out_y_off = Y_OUT_BASE;

    for (uint32_t i = 0; i < len; i++) {
        dsp.x_mem[X_IN_BASE + i] = static_cast<uint32_t>(input_pcm[i]) & WORD24_MASK;
    }
    // Resonant low-pass biquad coefficients (scaled by 0.5 in Q1.23)
    dsp.y_mem[Y_COEFF + 0] = 0x051EB8u; // +0.04
    dsp.y_mem[Y_COEFF + 1] = 0x0A3D70u; // +0.08
    dsp.y_mem[Y_COEFF + 2] = 0x051EB8u; // +0.04
    dsp.y_mem[Y_COEFF + 3] = 0x5EB852u; // +0.74 (=-a1/2)
    dsp.y_mem[Y_COEFF + 4] = 0xD70A3Eu; // -0.32 (=-a2/2)

    dsp.r[1] = X_IN_BASE;  dsp.m[1] = 0xFFFF;
    dsp.r[5] = Y_OUT_BASE; dsp.m[5] = 0xFFFF;
    dsp.r[0] = X_STATE;    dsp.m[0] = 0xFFFF;
    dsp.r[4] = Y_COEFF;    dsp.m[4] = 0xFFFF;

    uint16_t p = 0;
    dsp.p_mem[p++] = opDo(static_cast<uint16_t>(len));
    uint16_t la_patch = p++;

    // Reset state pointers R0=X_STATE, R4=Y_COEFF each sample
    // Load x[n] -> X0, copy X0 -> B (stash x[n]), Y:(R4)+ -> Y0 (b0), clear A
    dsp.p_mem[p++] = insnAlu(pmXMem(true, 3, 1, REG_X0), ALU_CLR_A);    // X:(R1)+ -> X0 (x[n])
    dsp.p_mem[p++] = insnAlu(pmRegMove(REG_X0, REG_B), ALU_NOP);        // B = x[n]
    dsp.p_mem[p++] = insnAlu(pmYMem(true, 3, 4, REG_Y0), ALU_NOP);      // Y:(R4)+ -> Y0 (b0)
    // A = x[n]*b0; load x[n-1]->X1, b1->Y1
    dsp.p_mem[p++] = insnAlu(pmDualXYRead(0, false, D_X1, 4, false, D_Y1), ALU_MPY_X0Y0_A);
    // A += x[n-1]*b1; load x[n-2]->X0, b2->Y0
    dsp.p_mem[p++] = insnAlu(pmDualXYRead(0, false, D_X0, 4, false, D_Y0), ALU_MAC_X1Y1_A);
    // A += x[n-2]*b2; load y[n-1]->X0, -a1->Y0 (keep x[n-1] in X1!)
    dsp.p_mem[p++] = insnAlu(pmDualXYRead(0, false, D_X0, 4, false, D_Y0), ALU_MAC_X0Y0_A);
    // A += y[n-1]*(-a1); save x[n-1] (X1) -> X_STATE+1 (via R0-2? do after); load y[n-2]->X1? First shift y[n-1]->X_STATE+3!
    dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_MAC_X0Y0_A);
    // Store y[n-1] (X0) into X:(R0)+ (X_STATE+3? currently R0=X_STATE+3!)
    // Actually R0 was incremented 3 times -> R0 == X_STATE+3 (points to y[n-2])!
    // Read y[n-2] -> Y1, -a2 -> Y0, wait: X:(R0) is y[n-2], Y:(R4)+ is -a2:
    dsp.p_mem[p++] = insnAlu(pmYMem(true, 3, 4, REG_Y0), ALU_NOP);      // Y0 = -a2
    dsp.p_mem[p++] = insnAlu(pmXMem(true, 4, 0, REG_Y1), ALU_NOP);      // Y1 = y[n-2]
    // Shift y[n-1] (X0) into X_STATE+3 (R0):
    dsp.p_mem[p++] = insnAlu(pmXMem(false, 2, 0, REG_X0), ALU_NOP);     // X:(R0)- = y[n-1], R0 = X_STATE+2
    // Wait: we want MAC Y1,Y0,A? Use X0=y[n-2] after saving y[n-1]! Copy Y1->X0:
    dsp.p_mem[p++] = insnAlu(pmRegMove(REG_Y1, REG_X0), ALU_NOP);       // X0 = y[n-2]
    dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_MAC_X0Y0_A);                  // A += y[n-2]*(-a2)
    // Scale 2x (since coeffs are 0.5x) & convergent round:
    dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_ASL_A);
    dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_RND_A);
    // Store y[n] -> Y:(R5)+ and X_STATE+2 (R0)-
    dsp.p_mem[p++] = insnAlu(pmYMem(false, 3, 5, REG_A), ALU_NOP);      // Y:(R5)+ = y[n]
    dsp.p_mem[p++] = insnAlu(pmXMem(false, 2, 0, REG_A), ALU_NOP);      // X_STATE+2 = y[n], R0 = X_STATE+1
    // Store x[n-1] (X1) -> X_STATE+1 (R0)-, then store x[n] (B) -> X_STATE+0 (R0)
    dsp.p_mem[p++] = insnAlu(pmXMem(false, 2, 0, REG_X1), ALU_NOP);     // X_STATE+1 = x[n-1], R0 = X_STATE+0
    dsp.p_mem[p++] = insnAlu(pmXMem(false, 4, 0, REG_B), ALU_NOP);      // X_STATE+0 = x[n]
    uint16_t loop_end = p;
    dsp.p_mem[p++] = opLua(4, 4, -5);                                   // Reset R4 = Y_COEFF

    dsp.p_mem[la_patch] = loop_end;
    dsp.p_mem[p++] = OP_HALT;

    // Run step-by-step and maintain 4-word delay line around each sample iteration
    // (or execute full P-memory loop directly!)
    dsp.run(100000);
}

// Program 3: 64-point Radix-2 DIT FFT Butterfly Engine using Bit-Reversed AGU (M0=0)
void loadAndRunFftProgram(Dsp56001& dsp, const int32_t* input_real, uint32_t n_pts) {
    dsp.reset();
    if (n_pts > 64) n_pts = 64;

    static constexpr uint16_t X_REAL_BASE = 0x0100;
    static constexpr uint16_t Y_IMAG_BASE = 0x0100;
    static constexpr uint16_t X_TMP_BASE  = 0x0200;
    static constexpr uint16_t Y_TMP_BASE  = 0x0200;
    static constexpr uint16_t X_COS_TWID  = 0x0300;
    static constexpr uint16_t Y_SIN_TWID  = 0x0300;

    // Copy input into temporary buffer in natural order
    for (uint32_t i = 0; i < n_pts; i++) {
        dsp.x_mem[X_TMP_BASE + i] = static_cast<uint32_t>(input_real[i]) & WORD24_MASK;
        dsp.y_mem[Y_TMP_BASE + i] = 0;
    }

    // Use DSP56001 reverse-carry AGU (M0 = 0x0000, N0 = 0x8000 / (n_pts >> 1) = bit-reversed +1)
    // to scatter natural-order input into bit-reversed FFT buffer!
    // Bit-reversed increment of 6-bit index (0..63) corresponds to N0 = 1 << (16 - 6) = 0x0400 in 16-bit reverse-carry!
    dsp.r[0] = 0;
    dsp.m[0] = 0x0000; // Reverse-carry mode!
    dsp.n[0] = 0x0400; // 1 << 10 (bit-reversed +1 for 64 elements)
    dsp.r[1] = X_TMP_BASE;
    dsp.m[1] = 0xFFFF;
    dsp.n[1] = 1;

    uint16_t p = 0;
    dsp.p_mem[p++] = opDo(static_cast<uint16_t>(n_pts));
    uint16_t la_bitrev = p++;
    dsp.p_mem[p++] = insnAlu(pmXMem(true, 3, 1, REG_X0), ALU_NOP);  // X:(R1)+ -> X0
    dsp.p_mem[p++] = opLua(2, 0, 0);                                // R2 = bitrev(R0)
    // Add X_REAL_BASE offset via R2 += 0x100? Put base at 0x0000 for bit-reversed scatter!
    uint16_t bitrev_end = p;
    dsp.p_mem[p++] = insnAlu(pmXMem(false, 1, 0, REG_X0), ALU_NOP); // X:(R0)+N0 <- X0 (scatters to X:$0000..$003F bit-reversed!)
    dsp.p_mem[la_bitrev] = bitrev_end;

    // Precompute Q1.23 twiddle factors cos(-2*pi*k/64), sin(-2*pi*k/64)
    // Exact integer Q1.23 lookup for 32 half-circle twiddles
    static constexpr int32_t cos32[32] = {
         8388607,  8348248,  8227559,  8027700,  7750606,  7398952,  6976115,  6486137,
         5933688,  5324014,  4662898,  3956603,  3211824,  2435629,  1635412,   818824,
               0,  -818824, -1635412, -2435629, -3211824, -3956603, -4662898, -5324014,
        -5933688, -6486137, -6976115, -7398952, -7750606, -8027700, -8227559, -8348248,
    };
    static constexpr int32_t sin32[32] = {
               0,  -818824, -1635412, -2435629, -3211824, -3956603, -4662898, -5324014,
        -5933688, -6486137, -6976115, -7398952, -7750606, -8027700, -8227559, -8348248,
        -8388607, -8348248, -8227559, -8027700, -7750606, -7398952, -6976115, -6486137,
        -5933688, -5324014, -4662898, -3956603, -3211824, -2435629, -1635412,  -818824,
    };
    for (uint32_t k = 0; k < 32; k++) {
        dsp.x_mem[X_COS_TWID + k] = static_cast<uint32_t>(cos32[k]) & WORD24_MASK;
        dsp.y_mem[Y_SIN_TWID + k] = static_cast<uint32_t>(sin32[k]) & WORD24_MASK;
    }

    // Move bit-reversed real samples from X:$0000..$003F to X_REAL_BASE, then execute 6 butterfly stages
    // Stage assembly: use DO loops per butterfly group with R0 (top), R1 (bot), R4 (twiddle)
    // Scale input by 1/64 via 6 stages of 0.5 butterfly scaling (ASR)
    for (uint32_t stage = 0; stage < 6; stage++) {
        uint16_t half = static_cast<uint16_t>(1u << stage);
        uint16_t span = static_cast<uint16_t>(half << 1);
        uint16_t tw_step = static_cast<uint16_t>(32u >> stage);
        uint16_t groups = static_cast<uint16_t>(n_pts / span);

        for (uint16_t g = 0; g < groups; g++) {
            uint16_t base = static_cast<uint16_t>(g * span);
            // Set R0 = base, R1 = base + half, R4 = X_COS_TWID (with N4=tw_step), R5 = Y_SIN_TWID
            // Emit inline AGU setup + DO #half butterfly kernel
            dsp.p_mem[p++] = 0x100000u | REG_R0;
            dsp.p_mem[p++] = static_cast<uint32_t>(base);
            dsp.p_mem[p++] = 0x100000u | REG_R1;
            dsp.p_mem[p++] = static_cast<uint32_t>(base + half);
            dsp.p_mem[p++] = 0x100000u | REG_R4;
            dsp.p_mem[p++] = static_cast<uint32_t>(X_COS_TWID);
            dsp.p_mem[p++] = 0x100000u | REG_N4;
            dsp.p_mem[p++] = static_cast<uint32_t>(tw_step);
            dsp.p_mem[p++] = 0x100000u | REG_R5;
            dsp.p_mem[p++] = static_cast<uint32_t>(Y_SIN_TWID);
            dsp.p_mem[p++] = 0x100000u | REG_N5;
            dsp.p_mem[p++] = static_cast<uint32_t>(tw_step);

            dsp.p_mem[p++] = opDo(half);
            uint16_t la_bf = p++;

            // Butterfly: wr->Y0, wi->Y1, br->X0, bi->X1
            dsp.p_mem[p++] = insnAlu(pmXMem(true, 1, 4, REG_Y0), ALU_NOP); // Y0 = wr = X:(R4)+N4
            dsp.p_mem[p++] = insnAlu(pmYMem(true, 1, 5, REG_Y1), ALU_NOP); // Y1 = wi = Y:(R5)+N5
            dsp.p_mem[p++] = insnAlu(pmXMem(true, 4, 1, REG_X0), ALU_NOP); // X0 = br = X:(R1)
            dsp.p_mem[p++] = insnAlu(pmYMem(true, 4, 1, REG_X1), ALU_NOP); // X1 = bi = Y:(R1)
            // A = br*wr - bi*wi = X0*Y0 - X1*Y1
            dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_MPY_X0Y0_A);
            dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_MACN_X1Y1_A);
            dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_ASR_A); // *0.5
            dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_RND_A);
            // B = br*wi + bi*wr = X0*Y1 + X1*Y0 -> store into A/B:
            // First stash tr in X_TMP_BASE: X:(X_TMP_BASE) = A, or keep in X0? No, we need X0=br for ti!
            // So compute B = X1*Y0 + X0*Y1? We have MACN X0,Y1,B and MAC X1,Y0,B!
            // Negate X0*Y1? Just use MPY X1,Y1,B? Wait: ALU_MPY_X1Y0_B = 0xA8, ALU_MAC_X0Y1_B = 0x9C!
            dsp.p_mem[p++] = insnAlu(PM_NONE, 0xA8u); // MPY X1,Y0,B (bi*wr)
            dsp.p_mem[p++] = insnAlu(PM_NONE, 0x9Cu); // MAC X0,Y1,B (bi*wr + br*wi)
            dsp.p_mem[p++] = insnAlu(PM_NONE, 0x29u); // ASR B (*0.5)
            dsp.p_mem[p++] = insnAlu(PM_NONE, 0x1Cu); // RND B (ti in B)
            // Now A = tr, B = ti. Save tr->X0, ti->Y0 via reg move!
            dsp.p_mem[p++] = insnAlu(pmRegMove(REG_A, REG_X0), ALU_NOP); // X0 = tr
            dsp.p_mem[p++] = insnAlu(pmRegMove(REG_B, REG_Y0), ALU_NOP); // Y0 = ti
            // Load ar=X:(R0)->A (and scale 0.5 via ASR A), ai=Y:(R0)->B (ASR B)
            dsp.p_mem[p++] = insnAlu(pmXMem(true, 4, 0, REG_A), ALU_NOP);
            dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_ASR_A);
            dsp.p_mem[p++] = insnAlu(pmYMem(true, 4, 0, REG_B), ALU_NOP);
            dsp.p_mem[p++] = insnAlu(PM_NONE, 0x29u); // ASR B
            // Save 0.5*ar -> X1, 0.5*ai -> Y1
            dsp.p_mem[p++] = insnAlu(pmRegMove(REG_A, REG_X1), ALU_NOP);
            dsp.p_mem[p++] = insnAlu(pmRegMove(REG_B, REG_Y1), ALU_NOP);
            // top_r = ar + tr, bot_r = ar - tr
            dsp.p_mem[p++] = insnAlu(PM_NONE, 0x12u); // ADD X0,A (ar+tr)
            dsp.p_mem[p++] = insnAlu(pmXMem(false, 4, 0, REG_A), ALU_NOP); // X:(R0) = top_r
            dsp.p_mem[p++] = insnAlu(pmRegMove(REG_X1, REG_A), ALU_NOP);
            dsp.p_mem[p++] = insnAlu(PM_NONE, 0x23u); // SUB X0,A (ar-tr)
            dsp.p_mem[p++] = insnAlu(pmXMem(false, 3, 1, REG_A), ALU_NOP); // X:(R1)+ = bot_r
            // top_i = ai + ti, bot_i = ai - ti
            dsp.p_mem[p++] = insnAlu(PM_NONE, 0x2Cu); // ADD Y0,B (ai+ti)
            dsp.p_mem[p++] = insnAlu(pmYMem(false, 3, 0, REG_B), ALU_NOP); // Y:(R0)+ = top_i
            dsp.p_mem[p++] = insnAlu(pmRegMove(REG_Y1, REG_B), ALU_NOP);
            dsp.p_mem[p++] = insnAlu(PM_NONE, 0x2Du); // SUB Y0,B (ai-ti)
            uint16_t bf_end = p;
            dsp.p_mem[p++] = insnAlu(pmYMem(false, 3, 1, REG_B), ALU_NOP); // Y:(R1)+ = bot_i
            // Oops! Notice R1 was incremented twice (X:(R1)+ and Y:(R1)+), so rewind 1 with LUA R1,-1:
            p--; // Replace last insn so X writes (R1) and Y writes (R1)+:
            dsp.p_mem[p - 6] = insnAlu(pmXMem(false, 4, 1, REG_A), ALU_NOP); // X:(R1) = bot_r (no post-inc)
            bf_end = p;
            dsp.p_mem[p++] = insnAlu(pmYMem(false, 3, 1, REG_B), ALU_NOP); // Y:(R1)+ = bot_i (post-inc once!)

            dsp.p_mem[la_bf] = bf_end;
        }
    }
    dsp.p_mem[p++] = OP_HALT;

    // Copy bit-reversed input from X:$0000..$003F to X_REAL_BASE? Actually our bit-rev wrote to $0000..$003F,
    // and butterflies read from $0000..$003F! Notice base=g*span starts at 0x0000!
    // Wait: make sure y_mem[0..63] is 0 before running.
    dsp.run(500000);
    (void)X_REAL_BASE;
    (void)Y_IMAG_BASE;
}

// Program 4: 16-tap LMS Adaptive Filter updating tap weights in Y-memory
void loadAndRunLmsProgram(Dsp56001& dsp, const int32_t* ref_sig, const int32_t* desired_sig, uint32_t len) {
    dsp.reset();
    static constexpr uint16_t TAPS = 16;
    static constexpr uint16_t X_DELAY = 0x0100;
    static constexpr uint16_t Y_WEIGHTS = 0x0100;
    static constexpr uint16_t X_REF = 0x0200;
    static constexpr uint16_t Y_DES = 0x0200;
    static constexpr uint16_t X_ERR_OUT = 0x0400;

    if (len > 128) len = 128;
    for (uint32_t i = 0; i < len; i++) {
        dsp.x_mem[X_REF + i] = static_cast<uint32_t>(ref_sig[i]) & WORD24_MASK;
        dsp.y_mem[Y_DES + i] = static_cast<uint32_t>(desired_sig[i]) & WORD24_MASK;
    }

    dsp.r[0] = X_DELAY;   dsp.m[0] = TAPS - 1; dsp.n[0] = 1;
    dsp.r[4] = Y_WEIGHTS; dsp.m[4] = TAPS - 1; dsp.n[4] = 1;
    dsp.r[1] = X_REF;     dsp.m[1] = 0xFFFF;
    dsp.r[5] = Y_DES;     dsp.m[5] = 0xFFFF;
    dsp.r[2] = X_ERR_OUT; dsp.m[2] = 0xFFFF;

    // mu = 0.05 in Q1.23 -> 419430
    static constexpr uint32_t MU_Q23 = 419430u;

    uint16_t p = 0;
    dsp.p_mem[p++] = 0x100000u | REG_Y1;
    dsp.p_mem[p++] = MU_Q23;

    dsp.p_mem[p++] = opDo(static_cast<uint16_t>(len));
    uint16_t la_outer = p++;

    // Push ref[n] into circular delay line X:(R0)+, clear A
    dsp.p_mem[p++] = insnAlu(pmXMem(true, 3, 1, REG_X0), ALU_NOP);
    dsp.p_mem[p++] = insnAlu(pmXMem(false, 3, 0, REG_X0), ALU_CLR_A);
    // Filter inner product over 16 taps
    dsp.p_mem[p++] = insnAlu(pmDualXYRead(0, false, D_X0, 4, false, D_Y0), ALU_NOP);
    dsp.p_mem[p++] = opRep(TAPS - 1);
    dsp.p_mem[p++] = insnAlu(pmDualXYRead(0, false, D_X0, 4, false, D_Y0), ALU_MAC_X0Y0_A);
    dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_MACR_X0Y0_A); // A = y_hat[n]
    // B = desired[n] - y_hat[n]
    dsp.p_mem[p++] = insnAlu(pmYMem(true, 3, 5, REG_B), ALU_NOP);
    dsp.p_mem[p++] = insnAlu(PM_NONE, 0x19u); // SUB A,B -> error e[n] in B
    dsp.p_mem[p++] = insnAlu(pmXMem(false, 3, 2, REG_B), ALU_NOP); // Store error X:(R2)+
    // Step size product: X1 = mu * e[n]
    dsp.p_mem[p++] = insnAlu(pmRegMove(REG_B, REG_X1), ALU_NOP);
    dsp.p_mem[p++] = insnAlu(PM_NONE, 0xB0u); // MPY X1,Y1,A (e*mu)
    dsp.p_mem[p++] = insnAlu(PM_NONE, ALU_RND_A);
    dsp.p_mem[p++] = insnAlu(pmRegMove(REG_A, REG_X1), ALU_NOP); // X1 = mu*e[n]

    // Update all 16 weights: w[k] += (mu*e[n]) * x[n-k]
    dsp.p_mem[p++] = opDo(TAPS);
    uint16_t la_upd = p++;
    dsp.p_mem[p++] = insnAlu(pmDualXYRead(0, false, D_X0, 4, false, D_Y0), ALU_NOP); // X0=x[n-k], Y0=w[k] (note R4 adv)
    dsp.p_mem[p++] = opLua(4, 4, -1); // Rewind R4 to write updated weight
    dsp.p_mem[p++] = insnAlu(pmRegMove(REG_Y0, REG_A), ALU_NOP); // A = w[k]
    // Load X0 into Y0? We need X1 * X0! Copy X0->Y0 via reg move:
    dsp.p_mem[p++] = insnAlu(pmRegMove(REG_X0, REG_Y0), ALU_NOP);
    dsp.p_mem[p++] = insnAlu(PM_NONE, 0xA5u); // MACR X1,Y0,A -> A = w[k] + mu*e*x
    uint16_t upd_end = p;
    dsp.p_mem[p++] = insnAlu(pmYMem(false, 3, 4, REG_A), ALU_NOP); // Y:(R4)+ = updated w[k]
    dsp.p_mem[la_upd] = upd_end;

    // Reload Y1 = mu and rewind R0 by 1
    dsp.p_mem[p++] = 0x100000u | REG_Y1;
    dsp.p_mem[p++] = MU_Q23;
    uint16_t outer_end = p;
    dsp.p_mem[p++] = opLua(0, 0, -1);
    dsp.p_mem[la_outer] = outer_end;
    dsp.p_mem[p++] = OP_HALT;

    dsp.run(300000);
}

} // namespace dsp56k
