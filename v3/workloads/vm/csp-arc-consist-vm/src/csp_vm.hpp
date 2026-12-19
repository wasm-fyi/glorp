#ifndef CSP_VM_HPP
#define CSP_VM_HPP

#include <stdint.h>
#include <stddef.h>

namespace csp {

enum ArcOp : uint32_t {
    ARC_NEQ          = 0,
    ARC_LT_OFFSET    = 1,
    ARC_ABS_DIFF_NEQ = 2,
    ARC_NOT_OVERLAP  = 3,
};

struct Arc {
    uint32_t xi;
    uint32_t xj;
    uint32_t op;
    uint32_t param;
};

struct CspContext {
    uint32_t n_vars;
    uint32_t n_arcs;
    uint64_t *doms;
    Arc *arcs;
    uint32_t *rev_head;
    uint32_t *rev_cnt;
    uint32_t *rev_arcs;
    uint32_t *queue;
    uint8_t *in_q;
    uint32_t q_cap;
    uint32_t revisions;
    uint32_t wipeouts;
};

struct CspBuilder {
    uint32_t n_vars;
    uint64_t *doms;
    Arc *arcs;
    uint32_t n_arcs;
    uint32_t cap_arcs;

    void init(uint32_t vars, uint64_t init_dom, uint32_t max_arcs);
    void add_bidir_arc(uint32_t a, uint32_t b, uint32_t op, uint32_t param);
    void add_dir_arc(uint32_t a, uint32_t b, uint32_t op, uint32_t param);
    void add_alldiff(const uint32_t *vars, uint32_t count);
    void build_csr(CspContext &ctx);
};

uint64_t run_csp_suite(uint32_t &fail_mask);

} // namespace csp

extern "C" int32_t csp_mac_solve_v3(csp::CspContext *ctx, uint64_t *save_base);

#endif
