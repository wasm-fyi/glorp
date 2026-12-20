#pragma once
#include "jv.hpp"

namespace jqvm {

static constexpr uint32_t MAX_CODE = 1024;
static constexpr uint32_t MAX_CONSTS = 128;
static constexpr uint32_t MAX_STACK = 128;
static constexpr uint32_t MAX_ARR_STACK = 32;
static constexpr uint32_t MAX_VARS = 16;
static constexpr uint32_t MAX_FORKS = 128;
static constexpr uint32_t MAX_CALLS = 64;

enum Op : uint8_t {
    OP_YIELD = 0,       // yields top of stack to output callback / collector and backtracks
    OP_LOADK,           // pushes consts[arg]
    OP_DUP,             // duplicates top
    OP_DUP2,            // pushes stack[sp-2]
    OP_POP,
    OP_SWAP,
    OP_VAR_STORE,       // pops top into vars[arg]
    OP_VAR_LOAD,        // pushes vars[arg]
    OP_ACC_STORE,       // pops top into persistent acc[arg] (not rolled back)
    OP_ACC_LOAD,        // pushes persistent acc[arg]
    OP_INDEX,           // pops key (str/int) & target, pushes target[key] (arg=1 => optional '?')
    OP_INDEX_K,         // pops target, pushes target[consts[arg]] (imm=1 => optional '?')
    OP_EACH,            // pops arr/obj, yields elements via fork points (arg=1 => optional '?')
    OP_RANGE,           // pops hi, lo; yields lo..hi-1 via fork points
    OP_FORK,            // pushes alt fork at arg, continues
    OP_BACKTRACK,       // unwinds to latest fork point (or terminates)
    OP_SELECT,          // pops cond; if falsy, backtracks (top of stack remains input!)
    OP_SUBEXP_BEGIN,    // pushes new array collector + end fork at arg
    OP_SUBEXP_APPEND,   // pops top, appends to current array collector, backtracks
    OP_SUBEXP_END,      // pops array collector, pushes collected array
    OP_OBJ_NEW,         // pushes empty object
    OP_OBJ_SET_K,       // pops val, pops obj (or modifies top obj): sets consts[arg] = val, pushes obj
    OP_ADD,
    OP_SUB,
    OP_MUL,
    OP_DIV,
    OP_EQ,
    OP_NEQ,
    OP_LT,
    OP_LE,
    OP_GT,
    OP_GE,
    OP_NOT,
    OP_LENGTH,
    OP_KEYS,
    OP_TYPE,
    OP_HAS,
    OP_ALT_MARK,        // sets alt_hit[arg] = 1
    OP_ALT_TEST,        // if alt_hit[arg] != 0, backtracks; else continues
    OP_ALT_CLEAR,       // sets alt_hit[arg] = 0
    OP_CALL,            // calls subroutine at arg
    OP_RET              // returns from subroutine
};

struct Instr {
    Op op;
    int32_t arg;
    int32_t imm;
};

enum ForkKind : uint8_t {
    FK_ALT = 0,
    FK_EACH_ARR = 1,
    FK_EACH_OBJ = 2,
    FK_RANGE = 3
};

struct ForkPoint {
    uint32_t pc;
    uint32_t sp;
    uint32_t arr_sp;
    uint32_t call_sp;
    ForkKind kind;
    Jv container;
    int64_t idx;
    int64_t limit;
    Jv saved_vars[MAX_VARS];
    Jv saved_stack[16];
};

class JqVM {
public:
    Instr code[MAX_CODE];
    uint32_t code_len;

    Jv consts[MAX_CONSTS];
    uint32_t const_len;

    Jv stack[MAX_STACK];
    uint32_t sp;

    Jv arr_stack[MAX_ARR_STACK];
    uint32_t arr_sp;

    Jv vars[MAX_VARS];
    Jv acc[MAX_VARS];
    uint8_t alt_hit[16];

    ForkPoint forks[MAX_FORKS];
    uint32_t fork_sp;

    uint32_t call_ret[MAX_CALLS];
    uint32_t call_sp;

    Jv outputs[128];
    uint32_t out_len;
    uint64_t steps;
    uint32_t backtracks;

    void reset();
    int32_t add_const(Jv v);
    uint32_t emit(Op op, int32_t arg = 0, int32_t imm = 0);
    void patch_arg(uint32_t idx, int32_t arg);

    bool run(uint32_t start_pc, Jv input, uint64_t max_steps = 250000ULL);
    uint64_t hash_outputs(uint64_t seed) const;

private:
    bool do_backtrack(uint32_t& pc);
    void push_fork(uint32_t pc, uint32_t save_sp, ForkKind kind, Jv cont = jv_null(), int64_t idx = 0, int64_t lim = 0);
};

} // namespace jqvm
