#ifndef GM_COMPILER_HPP
#define GM_COMPILER_HPP

#include <stdint.h>
#include <stddef.h>

namespace gm {

enum Op : uint32_t {
    GM_RET_TOP    = 0,
    GM_PUSHGLOBAL = 1,
    GM_PUSHINT    = 2,
    GM_PUSH       = 3,
    GM_MKAP       = 4,
    GM_UPDATE     = 5,
    GM_POP        = 6,
    GM_SLIDE      = 7,
    GM_ALLOC      = 8,
    GM_EVAL       = 9,
    GM_ADD        = 10,
    GM_SUB        = 11,
    GM_MUL        = 12,
    GM_DIV        = 13,
    GM_EQ         = 14,
    GM_LT         = 15,
    GM_COND       = 16,
    GM_JMP        = 17,
    GM_MKCONS     = 18,
    GM_MKNIL      = 19,
    GM_HEAD       = 20,
    GM_TAIL       = 21,
    GM_ISNIL      = 22,
    GM_UNWIND     = 23,
};

struct Insn {
    uint32_t op;
    int32_t a;
    int32_t b;
};

struct ScEntry {
    uint32_t code_pc;
    uint32_t arity;
};

struct GmBuilder {
    ScEntry *scs;
    uint32_t n_scs;
    uint32_t max_scs;
    Insn *code;
    uint32_t len;
    uint32_t cap;

    void init(uint32_t max_sc, uint32_t max_insns);
    uint32_t begin_sc(uint32_t arity);
    uint32_t emit(uint32_t op, int32_t a = 0, int32_t b = 0);
    void end_sc(uint32_t arity);
};

uint64_t run_gmachine_suite(uint32_t &fail_mask);

} // namespace gm

extern "C" int64_t gm_eval_program(
    const gm::ScEntry *sc_tbl,
    int32_t n_scs,
    const gm::Insn *code,
    int32_t entry_sc,
    int32_t *out_stats
);

#endif
