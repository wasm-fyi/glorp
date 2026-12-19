module vm;

import nanbox;
import cap_table;

const uint MAX_STACK  = 64;
const uint MAX_LOCALS = 16;
const uint MAX_CODE   = 256;

enum Opcode : char {
    OP_LOAD_F64,
    OP_LOAD_I8_SEXT,
    OP_LOAD_I16_SEXT,
    OP_LOAD_NIL,
    OP_LOAD_LOCAL,
    OP_STORE_LOCAL,
    OP_ALLOC_CAP,
    OP_ATTENUATE_CAP,
    OP_REVOKE_CAP,
    OP_HOST_CALL,
    OP_IS_EXTERN,
    OP_ADD,
    OP_SUB,
    OP_MUL,
    OP_CMP_LT,
    OP_JMP,
    OP_JMP_IF_FALSE,
    OP_POP,
    OP_RET,
}

struct Instr {
    Opcode op;
    ichar imm8;
    short imm16;
    uint u32_arg;
    double f64_arg;
}

struct BytecodeProg {
    uint code_len;
    Instr[MAX_CODE] code;
}

struct VMState {
    nanbox::Value[MAX_STACK] stack;
    nanbox::Value[MAX_LOCALS] locals;
    uint sp;
    uint steps;
    uint traps;
    ulong trace_hash;
}

fn void push(VMState* vm, nanbox::Value v) @inline {
    if (vm.sp < MAX_STACK) {
        vm.stack[vm.sp++] = v;
    }
}

fn nanbox::Value pop(VMState* vm) @inline {
    if (vm.sp > 0) {
        return vm.stack[--vm.sp];
    }
    return nanbox::box_nil();
}

fn nanbox::Value exec_prog(VMState* vm, cap_table::CapTable* caps, BytecodeProg* prog) {
    vm.sp = 0;
    for (uint i = 0; i < MAX_LOCALS; i++) {
        vm.locals[i] = nanbox::box_nil();
    }
    uint pc = 0;
    uint budget = 4096;

    while (pc < prog.code_len && budget > 0) {
        budget--;
        vm.steps++;
        Instr ins = prog.code[pc];
        switch (ins.op) {
            case OP_LOAD_F64:
                push(vm, nanbox::box_f64(ins.f64_arg));
            case OP_LOAD_I8_SEXT:
                push(vm, nanbox::box_i8_sext(ins.imm8));
            case OP_LOAD_I16_SEXT:
                push(vm, nanbox::box_i16_sext(ins.imm16));
            case OP_LOAD_NIL:
                push(vm, nanbox::box_nil());
            case OP_LOAD_LOCAL:
                uint li = (uint)ins.imm8 & 0xF;
                push(vm, vm.locals[li]);
            case OP_STORE_LOCAL:
                uint si = (uint)ins.imm8 & 0xF;
                vm.locals[si] = pop(vm);
            case OP_ALLOC_CAP:
                cap_table::CapKind kind = (cap_table::CapKind)(ins.imm8 & 7);
                nanbox::Value h = cap_table::alloc_cap(caps, kind, ins.u32_arg, (ulong)(uint)ins.imm16 * 0x9e3779b97f4a7c15);
                push(vm, h);
            case OP_ATTENUATE_CAP:
                nanbox::Value src = pop(vm);
                cap_table::CapStatus err = cap_table::CapStatus.CAP_OK;
                nanbox::Value derived = cap_table::attenuate(caps, src, ins.u32_arg, &err);
                if (err != cap_table::CapStatus.CAP_OK) vm.traps++;
                push(vm, derived);
            case OP_REVOKE_CAP:
                nanbox::Value target = pop(vm);
                if (!cap_table::revoke(caps, target)) vm.traps++;
            case OP_HOST_CALL:
                nanbox::Value arg_v = pop(vm);
                nanbox::Value h_v = pop(vm);
                int arg_i = nanbox::is_f64(arg_v) ? (int)nanbox::unbox_f64(arg_v) : nanbox::unbox_i32(arg_v);
                cap_table::CapStatus herr = cap_table::CapStatus.CAP_OK;
                nanbox::Value res = cap_table::host_invoke(caps, h_v, ins.u32_arg, arg_i, &herr);
                if (herr != cap_table::CapStatus.CAP_OK) vm.traps++;
                push(vm, res);
            case OP_IS_EXTERN:
                nanbox::Value v = pop(vm);
                push(vm, nanbox::box_bool(nanbox::is_extern(v)));
            case OP_ADD:
                nanbox::Value b = pop(vm);
                nanbox::Value a = pop(vm);
                if (!nanbox::is_f64(a) && !nanbox::is_f64(b) &&
                    nanbox::value_tag(a) == nanbox::TAG_INT && nanbox::value_tag(b) == nanbox::TAG_INT) {
                    push(vm, nanbox::box_i32(nanbox::unbox_i32(a) + nanbox::unbox_i32(b)));
                } else {
                    push(vm, nanbox::box_f64(nanbox::unbox_f64(a) + nanbox::unbox_f64(b)));
                }
            case OP_SUB:
                nanbox::Value b = pop(vm);
                nanbox::Value a = pop(vm);
                if (!nanbox::is_f64(a) && !nanbox::is_f64(b) &&
                    nanbox::value_tag(a) == nanbox::TAG_INT && nanbox::value_tag(b) == nanbox::TAG_INT) {
                    push(vm, nanbox::box_i32(nanbox::unbox_i32(a) - nanbox::unbox_i32(b)));
                } else {
                    push(vm, nanbox::box_f64(nanbox::unbox_f64(a) - nanbox::unbox_f64(b)));
                }
            case OP_MUL:
                nanbox::Value b = pop(vm);
                nanbox::Value a = pop(vm);
                if (!nanbox::is_f64(a) && !nanbox::is_f64(b) &&
                    nanbox::value_tag(a) == nanbox::TAG_INT && nanbox::value_tag(b) == nanbox::TAG_INT) {
                    push(vm, nanbox::box_i32(nanbox::unbox_i32(a) * nanbox::unbox_i32(b)));
                } else {
                    push(vm, nanbox::box_f64(nanbox::unbox_f64(a) * nanbox::unbox_f64(b)));
                }
            case OP_CMP_LT:
                nanbox::Value b = pop(vm);
                nanbox::Value a = pop(vm);
                if (!nanbox::is_f64(a) && !nanbox::is_f64(b) &&
                    nanbox::value_tag(a) == nanbox::TAG_INT && nanbox::value_tag(b) == nanbox::TAG_INT) {
                    push(vm, nanbox::box_bool(nanbox::unbox_i32(a) < nanbox::unbox_i32(b)));
                } else {
                    push(vm, nanbox::box_bool(nanbox::unbox_f64(a) < nanbox::unbox_f64(b)));
                }
            case OP_JMP:
                int delta = (int)ins.imm16;
                pc = (uint)((int)pc + delta);
                continue;
            case OP_JMP_IF_FALSE:
                nanbox::Value cond = pop(vm);
                bool truthy = (nanbox::value_tag(cond) == nanbox::TAG_BOOL && (cond & 1) != 0) ||
                              (nanbox::value_tag(cond) == nanbox::TAG_INT && nanbox::unbox_i32(cond) != 0);
                if (!truthy) {
                    int delta = (int)ins.imm16;
                    pc = (uint)((int)pc + delta);
                    continue;
                }
            case OP_POP:
                pop(vm);
            case OP_RET:
                nanbox::Value rv = pop(vm);
                vm.trace_hash ^= rv;
                vm.trace_hash *= 1099511628211;
                return rv;
        }
        vm.trace_hash ^= (ulong)ins.op ^ ((ulong)vm.sp << 8);
        vm.trace_hash *= 1099511628211;
        pc++;
    }
    return nanbox::box_nil();
}
