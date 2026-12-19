#ifndef FSUB_AST_HPP
#define FSUB_AST_HPP

#include <stddef.h>
#include <stdint.h>

namespace fsub {

enum TyTag : int32_t {
    TY_TOP = 1,
    TY_INT = 2,
    TY_VAR = 3,
    TY_ARR = 4,
    TY_ALL = 5,
    TY_RCD = 6,
};

enum TmTag : int32_t {
    TM_VAR = 10,
    TM_LIT = 11,
    TM_ABS = 12,
    TM_APP = 13,
    TM_TABS = 14,
    TM_TAPP = 15,
    TM_RCD = 16,
    TM_PROJ = 17,
};

struct Ty;
struct Tm;

struct TyField {
    int32_t label;
    const Ty* ty;
};

struct Ty {
    TyTag tag;
    int32_t idx;
    const Ty* a;
    const Ty* b;
    const TyField* fields;
    uint32_t n_fields;
};

struct TmField {
    int32_t label;
    const Tm* tm;
};

struct Tm {
    TmTag tag;
    int32_t val;
    const Ty* ty;
    const Tm* a;
    const Tm* b;
    const TmField* fields;
    uint32_t n_fields;
};

class Arena {
public:
    Arena() = default;
    void* alloc(size_t bytes, size_t align = 8);

    const Ty* ty_top();
    const Ty* ty_int();
    const Ty* ty_var(int32_t idx);
    const Ty* ty_arr(const Ty* dom, const Ty* cod);
    const Ty* ty_all(const Ty* bound, const Ty* body);
    const Ty* ty_rcd(const TyField* fields, uint32_t n);

    const Tm* tm_var(int32_t idx);
    const Tm* tm_lit(int32_t val);
    const Tm* tm_abs(const Ty* ann, const Tm* body);
    const Tm* tm_app(const Tm* fn, const Tm* arg);
    const Tm* tm_tabs(const Ty* bound, const Tm* body);
    const Tm* tm_tapp(const Tm* fn, const Ty* targ);
    const Tm* tm_rcd(const TmField* fields, uint32_t n);
    const Tm* tm_proj(const Tm* rcd, int32_t label);

private:
    const Ty* top_cached_ = nullptr;
    const Ty* int_cached_ = nullptr;
};

struct ProgramCase {
    const Tm* term;
    const Ty* sub_lhs[12];
    const Ty* sub_rhs[12];
    uint32_t n_sub;
    bool expect_well_typed_kernel;
    bool expect_well_typed_full;
};

uint32_t build_fsub_suite(Arena& arena, ProgramCase* out_cases, uint32_t max_cases);
uint32_t serialize_case(const ProgramCase& pc, int32_t* buf, uint32_t cap);
uint64_t verify_fsub_reference(const ProgramCase* cases, uint32_t n_cases);

} // namespace fsub

extern "C" {
__attribute__((import_module("fsub_gc"), import_name("eval_fsub_program")))
uint64_t gc_eval_fsub_program(uint32_t prog_ptr, uint32_t n_sub, int32_t mode);
}

#endif // FSUB_AST_HPP
