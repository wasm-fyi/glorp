#include "specializer.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

static GuestInstr gi(GuestOp op, int16_t imm16 = 0, int64_t imm64 = 0, double immf = 0.0) {
    GuestInstr g{};
    g.op = op;
    g.imm_i16 = imm16;
    g.imm_i64 = imm64;
    g.imm_f64 = immf;
    return g;
}

// 1. Classic 1st Futamura Projection:
// A tiny stack-based sub-VM interpreter loop inside GuestProgram!
// arg0 = static program selector (encodes 6 nibbles of sub-opcodes!)
// arg1 = dynamic input x
// arg2 = dynamic input y
// The interpreter decodes each 4-bit opcode from static arg0 in a loop and executes
// arithmetic/saturating float-to-int operations on dynamic (x, y).
static void build_subvm_interpreter(GuestProgram* p) {
    uint32_t n = 0;
    p->num_args = 3;
    p->num_locals = 4; // l0=prog, l1=acc, l2=step, l3=op

    // l0 = arg0 (static bytecode packed in 64-bit int), l1 = arg1 (dynamic acc), l2 = 0 (static pc)
    p->code[n++] = gi(GuestOp::LOAD_ARG, 0);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 0);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 1);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 1);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 0);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 2);

    uint32_t loop_pc = n; // pc 6
    // op = l0 & 0xF; l0 >>= 4
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 0);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 0xF);
    p->code[n++] = gi(GuestOp::BAND);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 3);
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 0);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 4);
    p->code[n++] = gi(GuestOp::SHR);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 0);

    // if op == 0 -> halt (return l1)
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 3);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 0);
    p->code[n++] = gi(GuestOp::CMP_EQ);
    uint32_t jz_not_halt = n++;

    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::HALT);

    p->code[jz_not_halt] = gi(GuestOp::JZ, static_cast<int16_t>(n));
    // Wait: CMP_EQ == 1 means op == 0 -> JZ jumps if CMP_EQ == 0!
    // Let's fix logic: JZ jumps if (op == 0) is FALSE (i.e. 0), so fallthrough is HALT!
    // Correct! When op != 0, CMP_EQ is 0, JZ jumps to dispatch!

    // op == 1: acc = acc + arg2
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 3);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 1);
    p->code[n++] = gi(GuestOp::CMP_EQ);
    uint32_t jz_op2 = n++;
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 2);
    p->code[n++] = gi(GuestOp::ADD);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 1);
    uint32_t jmp_next1 = n++;

    // op == 2: acc = acc * 3 + step
    p->code[jz_op2] = gi(GuestOp::JZ, static_cast<int16_t>(n));
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 3);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 2);
    p->code[n++] = gi(GuestOp::CMP_EQ);
    uint32_t jz_op3 = n++;
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 3);
    p->code[n++] = gi(GuestOp::MUL);
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 2);
    p->code[n++] = gi(GuestOp::ADD);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 1);
    uint32_t jmp_next2 = n++;

    // op == 3: acc = (acc ^ arg2) + trunc_sat_f64_s(f64(acc) * 0.625 + 1.5)
    p->code[jz_op3] = gi(GuestOp::JZ, static_cast<int16_t>(n));
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 3);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 3);
    p->code[n++] = gi(GuestOp::CMP_EQ);
    uint32_t jz_op4 = n++;
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 2);
    p->code[n++] = gi(GuestOp::BXOR);
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::I2F);
    p->code[n++] = gi(GuestOp::PUSH_F, 0, 0, 0.625);
    p->code[n++] = gi(GuestOp::FMUL);
    p->code[n++] = gi(GuestOp::PUSH_F, 0, 0, 1.5);
    p->code[n++] = gi(GuestOp::FADD);
    p->code[n++] = gi(GuestOp::F2I_SAT);
    p->code[n++] = gi(GuestOp::ADD);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 1);
    uint32_t jmp_next3 = n++;

    // op >= 4: acc = (acc << 1) - (arg2 & 0xFF)
    p->code[jz_op4] = gi(GuestOp::JZ, static_cast<int16_t>(n));
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 1);
    p->code[n++] = gi(GuestOp::SHL);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 2);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 0xFF);
    p->code[n++] = gi(GuestOp::BAND);
    p->code[n++] = gi(GuestOp::SUB);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 1);

    uint32_t next_pc = n;
    p->code[jmp_next1] = gi(GuestOp::JMP, static_cast<int16_t>(next_pc));
    p->code[jmp_next2] = gi(GuestOp::JMP, static_cast<int16_t>(next_pc));
    p->code[jmp_next3] = gi(GuestOp::JMP, static_cast<int16_t>(next_pc));

    // step += 1; if step < 12 goto loop_pc else halt
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 2);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 1);
    p->code[n++] = gi(GuestOp::ADD);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 2);
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 2);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 12);
    p->code[n++] = gi(GuestOp::CMP_LT);
    uint32_t jz_done = n++;
    p->code[n++] = gi(GuestOp::JMP, static_cast<int16_t>(loop_pc));
    p->code[jz_done] = gi(GuestOp::JZ, static_cast<int16_t>(n));
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::HALT);
    p->code_len = n;
}

// 2. Parameterized DSP / Polynomial + Saturating Quantizer:
// arg0 = static mode/gain config, arg1 = dynamic sample x, arg2 = dynamic bias y
static void build_dsp_quantizer(GuestProgram* p) {
    uint32_t n = 0;
    p->num_args = 3;
    p->num_locals = 3;

    // Static check: if (arg0 & 1) != 0, apply pre-scale x * 5 else x * 1 (folded to identity!)
    p->code[n++] = gi(GuestOp::LOAD_ARG, 0);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 1);
    p->code[n++] = gi(GuestOp::BAND);
    uint32_t jz_scale1 = n++;
    p->code[n++] = gi(GuestOp::LOAD_ARG, 1);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 5);
    p->code[n++] = gi(GuestOp::MUL);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 0);
    uint32_t jmp_after_scale = n++;

    p->code[jz_scale1] = gi(GuestOp::JZ, static_cast<int16_t>(n));
    p->code[n++] = gi(GuestOp::LOAD_ARG, 1);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 1);
    p->code[n++] = gi(GuestOp::MUL); // algebraic * 1 simplified!
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 0);

    p->code[jmp_after_scale] = gi(GuestOp::JMP, static_cast<int16_t>(n));

    // Dynamic branch: if arg2 < 0 -> clamp path, else normal path
    p->code[n++] = gi(GuestOp::LOAD_ARG, 2);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 0);
    p->code[n++] = gi(GuestOp::CMP_LT);
    uint32_t jz_nonneg = n++;

    // Negative arg2 path: l0 * 2 - arg2
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 0);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 2);
    p->code[n++] = gi(GuestOp::MUL);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 2);
    p->code[n++] = gi(GuestOp::SUB);
    p->code[n++] = gi(GuestOp::I2F);
    p->code[n++] = gi(GuestOp::PUSH_F, 0, 0, 1e12);
    p->code[n++] = gi(GuestOp::FMUL);
    p->code[n++] = gi(GuestOp::F2I_SAT); // saturates to INT32_MAX / INT32_MIN!
    p->code[n++] = gi(GuestOp::HALT);

    // Non-negative path: mix with static arg0 >> 1 and saturating f2i
    p->code[jz_nonneg] = gi(GuestOp::JZ, static_cast<int16_t>(n));
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 0);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 2);
    p->code[n++] = gi(GuestOp::ADD);
    p->code[n++] = gi(GuestOp::I2F);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 0);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 1);
    p->code[n++] = gi(GuestOp::SHR);
    p->code[n++] = gi(GuestOp::I2F);
    p->code[n++] = gi(GuestOp::FMUL);
    p->code[n++] = gi(GuestOp::PUSH_F, 0, 0, 0.25);
    p->code[n++] = gi(GuestOp::FMUL);
    p->code[n++] = gi(GuestOp::F2I_SAT);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 0);
    p->code[n++] = gi(GuestOp::BXOR);
    p->code[n++] = gi(GuestOp::HALT);
    p->code_len = n;
}

// 3. Dynamic loop + static polynomial/LFSR kernel
// arg0 = static poly/mask, arg1 = dynamic count, arg2 = dynamic seed
static void build_dynamic_loop_lfsr(GuestProgram* p) {
    uint32_t n = 0;
    p->num_args = 3;
    p->num_locals = 2; // l0 = dynamic count, l1 = dynamic acc

    p->code[n++] = gi(GuestOp::LOAD_ARG, 1);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 0);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 2);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 1);

    uint32_t hdr = n;
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 0);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 0);
    p->code[n++] = gi(GuestOp::CMP_LT);
    // if !(count < 0) -> check count == 0
    uint32_t jz_check = n++;
    // count < 0 -> return acc
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::HALT);

    p->code[jz_check] = gi(GuestOp::JZ, static_cast<int16_t>(n));
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 0);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 0);
    p->code[n++] = gi(GuestOp::CMP_EQ);
    uint32_t jz_body = n++;
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::HALT);

    p->code[jz_body] = gi(GuestOp::JZ, static_cast<int16_t>(n));
    // acc = ((acc << 1) ^ ((acc & 1) * static_poly)) + (static_poly & 7)
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 1);
    p->code[n++] = gi(GuestOp::SHL);
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 1);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 1);
    p->code[n++] = gi(GuestOp::BAND);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 0);
    p->code[n++] = gi(GuestOp::MUL);
    p->code[n++] = gi(GuestOp::BXOR);
    p->code[n++] = gi(GuestOp::LOAD_ARG, 0);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 7);
    p->code[n++] = gi(GuestOp::BAND);
    p->code[n++] = gi(GuestOp::ADD);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 1);

    // count -= 1
    p->code[n++] = gi(GuestOp::LOAD_LOCAL, 0);
    p->code[n++] = gi(GuestOp::PUSH_I, 0, 1);
    p->code[n++] = gi(GuestOp::SUB);
    p->code[n++] = gi(GuestOp::STORE_LOCAL, 0);
    p->code[n++] = gi(GuestOp::JMP, static_cast<int16_t>(hdr));
    p->code_len = n;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    GuestProgram* prog = static_cast<GuestProgram*>(glorp_malloc(sizeof(GuestProgram)));
    ResProgram* res = static_cast<ResProgram*>(glorp_malloc(sizeof(ResProgram)));
    Specializer* spec = static_cast<Specializer*>(glorp_malloc(sizeof(Specializer)));
    uint64_t digest = 0xCBF29CE484222325ULL;

    // Case 1: 1st Futamura Projection specializing sub-VM across 6 different fixed guest programs
    build_subvm_interpreter(prog);
    const int64_t sub_progs[6] = {
        0x012341234LL,
        0x043214321LL,
        0x033221144LL,
        0x01122334LL,
        0x04231421LL,
        0x02233114LL,
    };
    for (int p_idx = 0; p_idx < 6; ++p_idx) {
        ArgSpec specs[3] = {
            {BT::Static, sub_progs[p_idx]},
            {BT::Dynamic, 0},
            {BT::Dynamic, 0},
        };
        spec->specialize(prog, specs, res);
        // Must have folded away instruction fetches & loop counter
        if (res->static_folded_ops < 20 || res->block_count != 1) return 0xDEAD0001ULL;

        for (int t = 0; t < 8; ++t) {
            int64_t dyn_args[3] = {sub_progs[p_idx], 17 + t * 13, -9 + t * 7};
            int64_t g_out = exec_guest(prog, dyn_args);
            int64_t r_out = exec_residual(res, dyn_args);
            if (g_out != r_out) return 0xDEAD0002ULL;
            uint64_t pair[3] = {static_cast<uint64_t>(r_out), res->instr_count, res->static_folded_ops};
            digest = XXH64(pair, sizeof(pair), digest);
        }
    }

    // Case 2: Saturating float-to-int DSP quantizer specialization across 6 static configs
    build_dsp_quantizer(prog);
    for (int cfg = 0; cfg < 6; ++cfg) {
        int64_t static_cfg = 0x102 + cfg * 17;
        ArgSpec specs[3] = {
            {BT::Static, static_cfg},
            {BT::Dynamic, 0},
            {BT::Dynamic, 0},
        };
        spec->specialize(prog, specs, res);
        for (int t = -4; t < 6; ++t) {
            int64_t dyn_args[3] = {static_cfg, 1000 + t * 777, t * 25};
            int64_t g_out = exec_guest(prog, dyn_args);
            int64_t r_out = exec_residual(res, dyn_args);
            if (g_out != r_out) return 0xDEAD0003ULL;
            uint64_t pair[3] = {static_cast<uint64_t>(r_out), res->instr_count, res->algebraic_simplified};
            digest = XXH64(pair, sizeof(pair), digest);
        }
    }

    // Case 3: Polyvariant loop specialization on dynamic loop count + static LFSR poly
    build_dynamic_loop_lfsr(prog);
    const int64_t polys[4] = {0x1021, 0x8005, 0x04C11DB7LL, 0x1D};
    for (int pi = 0; pi < 4; ++pi) {
        ArgSpec specs[3] = {
            {BT::Static, polys[pi]},
            {BT::Dynamic, 0},
            {BT::Dynamic, 0},
        };
        spec->specialize(prog, specs, res);
        for (int cnt = 0; cnt <= 12; cnt += 3) {
            int64_t dyn_args[3] = {polys[pi], cnt, 0x5A + pi * 19 + cnt};
            int64_t g_out = exec_guest(prog, dyn_args);
            int64_t r_out = exec_residual(res, dyn_args);
            if (g_out != r_out) return 0xDEAD0004ULL;
            uint64_t pair[3] = {static_cast<uint64_t>(r_out), res->block_count, res->static_folded_ops};
            digest = XXH64(pair, sizeof(pair), digest);
        }
    }

    return digest;
}
