#include "parrot.hpp"

uint64_t run_pir_program(const PirProgram &prog) {
    parrot_gc_reset();

    int32_t iregs[16] = {0};
    int32_t call_ret[32] = {0};
    int32_t csp = 0;
    int32_t pc = 0;
    int32_t steps = 0;
    int32_t result_i = 0;

    while (steps < 8000 && pc < prog.len) {
        steps++;
        const PirInsn &in = prog.insns[pc];
        switch (in.op) {
        case PIR_SET_I_IC:
            iregs[in.a & 15] = in.b;
            pc++;
            break;
        case PIR_NEW_INT:
            parrot_new_int(in.a, in.b + iregs[0] * 3);
            pc++;
            break;
        case PIR_NEW_FLOAT:
            parrot_new_float(in.a, in.dval + static_cast<double>(iregs[0]) * 0.5);
            pc++;
            break;
        case PIR_NEW_STR:
            parrot_new_str(in.a, in.b ^ (iregs[0] * 257), in.c + (iregs[0] & 3));
            pc++;
            break;
        case PIR_NEW_ARRAY:
            parrot_new_array(in.a);
            pc++;
            break;
        case PIR_NEW_HASH:
            parrot_new_hash(in.a);
            pc++;
            break;
        case PIR_ADD_P:
            parrot_pmc_add(in.a, in.b, in.c);
            pc++;
            break;
        case PIR_MUL_P:
            parrot_pmc_mul(in.a, in.b, in.c);
            pc++;
            break;
        case PIR_GET_KEYED: {
            int32_t k = (in.c < 0) ? iregs[0] : in.c;
            parrot_pmc_get_keyed(in.a, in.b, k);
            pc++;
            break;
        }
        case PIR_SET_KEYED: {
            int32_t k = (in.b < 0) ? iregs[0] : in.b;
            iregs[4] = parrot_pmc_set_keyed(in.a, k, in.c);
            pc++;
            break;
        }
        case PIR_ELEMENTS:
            iregs[in.a & 15] = parrot_pmc_elements(in.b);
            pc++;
            break;
        case PIR_GET_INT:
            iregs[in.a & 15] = parrot_pmc_get_int(in.b);
            pc++;
            break;
        case PIR_ADD_I:
            iregs[in.a & 15] = iregs[in.b & 15] + in.c;
            pc++;
            break;
        case PIR_LT_I_BRANCH:
            if (iregs[in.a & 15] < iregs[in.b & 15]) {
                pc++;
            } else {
                pc = in.c;
            }
            break;
        case PIR_BRANCH:
            pc = in.a;
            break;
        case PIR_CALL_SUB:
            if (csp < 32) {
                call_ret[csp++] = pc + 1;
                parrot_push_frame(in.b);
                pc = in.a;
            } else {
                pc++;
            }
            break;
        case PIR_RET:
            parrot_pop_frame(in.a);
            if (csp > 0) {
                pc = call_ret[--csp];
            } else {
                pc = prog.len;
            }
            break;
        case PIR_HALT:
            result_i = iregs[in.a & 15];
            pc = prog.len;
            break;
        }
    }

    uint32_t call_refs = static_cast<uint32_t>(parrot_get_stat(0));
    uint32_t pmcs = static_cast<uint32_t>(parrot_get_stat(1));
    uint32_t tr = static_cast<uint32_t>(parrot_get_stat(2));
    uint32_t hi = tr ^ (call_refs << 12) ^ pmcs;
    uint32_t lo = static_cast<uint32_t>(result_i) ^ static_cast<uint32_t>(iregs[3] * 31) ^ static_cast<uint32_t>(steps);
    return (static_cast<uint64_t>(hi) << 32) | static_cast<uint64_t>(lo);
}
