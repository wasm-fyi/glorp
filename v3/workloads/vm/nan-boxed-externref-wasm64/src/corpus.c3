module corpus;

import vm;
import cap_table;

fn void emit(vm::BytecodeProg* p, vm::Opcode op, ichar imm8, short imm16, uint u32_arg, double f64_arg) {
    if (p.code_len < vm::MAX_CODE) {
        p.code[p.code_len++] = {op, imm8, imm16, u32_arg, f64_arg};
    }
}

// Program 0: Mixed NaN-boxed f64 / sign-extended integer loop + externref host clock sampling
fn void build_prog_mixed_loop(vm::BytecodeProg* p, int iters) {
    *p = {};
    // local 0 = counter, local 1 = accum (f64), local 2 = clock cap handle
    emit(p, OP_LOAD_I8_SEXT, (ichar)(-12), 0, 0, 0.0);
    emit(p, OP_STORE_LOCAL, 0, 0, 0, 0.0);
    emit(p, OP_LOAD_F64, 0, 0, 0, 1.5);
    emit(p, OP_STORE_LOCAL, 1, 0, 0, 0.0);
    emit(p, OP_ALLOC_CAP, (ichar)cap_table::CapKind.CAP_CLOCK, 41, cap_table::PERM_READ | cap_table::PERM_ATTEST, 0.0);
    emit(p, OP_STORE_LOCAL, 2, 0, 0, 0.0);

    uint loop_pc = p.code_len;
    emit(p, OP_LOAD_LOCAL, 0, 0, 0, 0.0);
    emit(p, OP_LOAD_I16_SEXT, 0, (short)iters, 0, 0.0);
    emit(p, OP_CMP_LT, 0, 0, 0, 0.0);
    uint br_exit = p.code_len;
    emit(p, OP_JMP_IF_FALSE, 0, 0, 0, 0.0);

    // accum = accum + host_call(clock, counter) * 0.125
    emit(p, OP_LOAD_LOCAL, 2, 0, 0, 0.0);
    emit(p, OP_LOAD_LOCAL, 0, 0, 0, 0.0);
    emit(p, OP_HOST_CALL, 0, 0, cap_table::PERM_READ, 0.0);
    emit(p, OP_LOAD_F64, 0, 0, 0, 0.125);
    emit(p, OP_MUL, 0, 0, 0, 0.0);
    emit(p, OP_LOAD_LOCAL, 1, 0, 0, 0.0);
    emit(p, OP_ADD, 0, 0, 0, 0.0);
    emit(p, OP_STORE_LOCAL, 1, 0, 0, 0.0);

    // counter = counter + 1
    emit(p, OP_LOAD_LOCAL, 0, 0, 0, 0.0);
    emit(p, OP_LOAD_I8_SEXT, 1, 0, 0, 0.0);
    emit(p, OP_ADD, 0, 0, 0, 0.0);
    emit(p, OP_STORE_LOCAL, 0, 0, 0, 0.0);

    int back_delta = (int)loop_pc - (int)p.code_len;
    emit(p, OP_JMP, 0, (short)back_delta, 0, 0.0);

    p.code[br_exit].imm16 = (short)((int)p.code_len - (int)br_exit);
    emit(p, OP_LOAD_LOCAL, 1, 0, 0, 0.0);
    emit(p, OP_RET, 0, 0, 0, 0.0);
}

// Program 1: Capability attenuation, permission enforcement, and use-after-revoke trapping
fn void build_prog_cap_bridge(vm::BytecodeProg* p, short seed_tag) {
    *p = {};
    // local 0 = root HMAC key cap (ALL perms), local 1 = attenuated read-only cap, local 2 = accum
    emit(p, OP_ALLOC_CAP, (ichar)cap_table::CapKind.CAP_KEY_HMAC, seed_tag, cap_table::PERM_ALL, 0.0);
    emit(p, OP_STORE_LOCAL, 0, 0, 0, 0.0);

    // Derive read-only child cap (no WRITE, no DERIVE) via externref table.copy
    emit(p, OP_LOAD_LOCAL, 0, 0, 0, 0.0);
    emit(p, OP_ATTENUATE_CAP, 0, 0, cap_table::PERM_READ | cap_table::PERM_ATTEST, 0.0);
    emit(p, OP_STORE_LOCAL, 1, 0, 0, 0.0);

    // Verify is_extern on derived handle
    emit(p, OP_LOAD_LOCAL, 1, 0, 0, 0.0);
    emit(p, OP_IS_EXTERN, 0, 0, 0, 0.0);
    emit(p, OP_POP, 0, 0, 0, 0.0);

    // Allowed READ call on attenuated cap
    emit(p, OP_LOAD_LOCAL, 1, 0, 0, 0.0);
    emit(p, OP_LOAD_I16_SEXT, 0, (short)(seed_tag * 13 - 77), 0, 0.0);
    emit(p, OP_HOST_CALL, 0, 0, cap_table::PERM_READ, 0.0);
    emit(p, OP_STORE_LOCAL, 2, 0, 0, 0.0);

    // Denied WRITE call on attenuated cap -> increments traps, returns nil
    emit(p, OP_LOAD_LOCAL, 1, 0, 0, 0.0);
    emit(p, OP_LOAD_I8_SEXT, 55, 0, 0, 0.0);
    emit(p, OP_HOST_CALL, 0, 0, cap_table::PERM_WRITE, 0.0);
    emit(p, OP_POP, 0, 0, 0, 0.0);

    // Allowed WRITE call on root cap
    emit(p, OP_LOAD_LOCAL, 0, 0, 0, 0.0);
    emit(p, OP_LOAD_I8_SEXT, (ichar)(-99), 0, 0, 0.0);
    emit(p, OP_HOST_CALL, 0, 0, cap_table::PERM_WRITE, 0.0);
    emit(p, OP_LOAD_LOCAL, 2, 0, 0, 0.0);
    emit(p, OP_ADD, 0, 0, 0, 0.0);
    emit(p, OP_STORE_LOCAL, 2, 0, 0, 0.0);

    // Revoke child cap, then attempt HOST_CALL (must trap as REVOKED)
    emit(p, OP_LOAD_LOCAL, 1, 0, 0, 0.0);
    emit(p, OP_REVOKE_CAP, 0, 0, 0, 0.0);
    emit(p, OP_LOAD_LOCAL, 1, 0, 0, 0.0);
    emit(p, OP_LOAD_I8_SEXT, 7, 0, 0, 0.0);
    emit(p, OP_HOST_CALL, 0, 0, cap_table::PERM_READ, 0.0);
    emit(p, OP_POP, 0, 0, 0, 0.0);

    // Revoke root cap cleanly
    emit(p, OP_LOAD_LOCAL, 0, 0, 0, 0.0);
    emit(p, OP_REVOKE_CAP, 0, 0, 0, 0.0);

    emit(p, OP_LOAD_LOCAL, 2, 0, 0, 0.0);
    emit(p, OP_RET, 0, 0, 0, 0.0);
}
