#ifndef SROA_IR_HPP
#define SROA_IR_HPP

#include <stdint.h>
#include <stddef.h>

namespace sroa {

static constexpr uint32_t MAX_INSNS = 128;
static constexpr uint32_t MAX_FIELDS = 4;
static constexpr uint16_t INVALID_SSA = 0xffffu;

enum Op : uint8_t {
    OP_CONST = 0,
    OP_ADD   = 1,
    OP_MUL   = 2,
    OP_XOR   = 3,
    OP_LOCAL_GET = 4,
    OP_LOCAL_SET = 5,
    OP_STRUCT_NEW = 6,   // fields[0..nfields-1]
    OP_STRUCT_GET = 7,   // lhs = struct SSA, field_idx = 0..3
    OP_STRUCT_SET = 8,   // lhs = struct SSA, rhs = val SSA, field_idx = 0..3
    OP_PHI_SELECT = 9,   // cond = aux, lhs = a, rhs = b
    OP_ESCAPE_RET = 10,  // lhs escapes
    OP_SINK_SCALAR = 11, // lhs observable scalar output
};

struct Insn {
    uint16_t id;
    Op op;
    uint8_t nfields;
    uint8_t field_idx;
    uint16_t lhs;
    uint16_t rhs;
    uint16_t aux;
    int32_t imm;
    uint16_t fields[MAX_FIELDS];
    bool dead;
    bool scalar_replaced;
};

struct FunctionIR {
    uint32_t tag;
    Insn insns[MAX_INSNS];
    uint32_t count;

    uint16_t emit(const Insn &in) {
        uint16_t idx = (uint16_t)count;
        Insn c = in;
        c.id = idx;
        insns[count++] = c;
        return idx;
    }
};

struct AccessPathRec {
    uint32_t ssa_id;
    uint32_t escape_flag;
    uint32_t field_idx;
    uint32_t field_mask;
};

struct SroaStats {
    uint32_t structs_total;
    uint32_t structs_eliminated;
    uint32_t structs_escaped;
    uint32_t gets_scalarized;
    uint32_t sets_scalarized;
    uint32_t phis_split;
    uint32_t dead_fields_pruned;
    uint32_t wasm_locals_allocated;
};

void build_sroa_suite(FunctionIR *funcs, uint32_t &out_count);
SroaStats run_sroa_pass(FunctionIR &fn, AccessPathRec *recs, uint32_t &rec_count, uint32_t max_recs);
uint64_t execute_ir(const FunctionIR &fn, uint32_t &out_allocs);

} // namespace sroa

extern "C" int32_t sroa_verify_escape_paths(const sroa::AccessPathRec *recs, int32_t count);

#endif
