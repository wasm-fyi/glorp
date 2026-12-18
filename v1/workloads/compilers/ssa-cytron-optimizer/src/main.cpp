#include "corpus.hpp"
#include "dce.hpp"
#include "dominator.hpp"
#include "ir.hpp"
#include "sccp.hpp"
#include "ssa_construct.hpp"
#include "ssa_deconstruct.hpp"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

namespace {

void push_u32(ssa::Vec<uint8_t> &out, uint32_t v) {
    out.push(static_cast<uint8_t>(v & 0xff));
    out.push(static_cast<uint8_t>((v >> 8) & 0xff));
    out.push(static_cast<uint8_t>((v >> 16) & 0xff));
    out.push(static_cast<uint8_t>((v >> 24) & 0xff));
}

void push_u64(ssa::Vec<uint8_t> &out, uint64_t v) {
    push_u32(out, static_cast<uint32_t>(v & 0xffffffffu));
    push_u32(out, static_cast<uint32_t>(v >> 32));
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    ssa::Vec<ssa::TestCase> corpus = ssa::build_ssa_corpus();
    ssa::Vec<uint8_t> digest_buf;
    digest_buf.reserve(32768);

    uint32_t total_phis = 0;
    uint32_t total_const_folded = 0;
    uint32_t total_br_folded = 0;
    uint32_t total_dead_removed = 0;
    uint32_t total_cycle_breaks = 0;

    for (uint32_t ci = 0; ci < corpus.size(); ci++) {
        ssa::TestCase &tc = corpus[ci];

        /* 1. Ground-truth execution BEFORE SSA construction & optimization */
        ssa::ExecResult before[3];
        for (uint32_t t = 0; t < 3; t++) {
            before[t] = ssa::interpret_function(tc.fn, tc.inputs[t], tc.nparams);
            if (!before[t].ok) return 0xDEAD000100000000ULL | (ci << 4) | t;
        }

        /* 2. Lengauer-Tarjan dominators & Cytron dominance frontiers */
        ssa::DomInfo dom = ssa::compute_dominators_and_frontiers(tc.fn);

        /* 3. Cytron minimal pruned SSA construction + strict dominance verification */
        ssa::SsaConstructStats cs = ssa::construct_pruned_ssa(tc.fn, dom);
        total_phis += cs.phis_inserted;
        if (!ssa::verify_ssa(tc.fn, dom)) return 0xDEAD000200000000ULL | ci;

        /* 4. Iterative Wegman-Zadeck SCCP + Copy/Phi simplification + Mark-Sweep DCE */
        for (int round = 0; round < 2; round++) {
            ssa::SccpStats ss = ssa::run_sccp(tc.fn);
            total_const_folded += ss.constants_folded;
            total_br_folded += ss.branches_folded;

            ssa::DceStats ds = ssa::run_simplify_and_dce(tc.fn);
            total_dead_removed += ds.dead_insts_removed;

            push_u32(digest_buf, ss.constants_folded);
            push_u32(digest_buf, ss.branches_folded);
            push_u32(digest_buf, ss.blocks_pruned);
            push_u32(digest_buf, ds.copies_propagated);
            push_u32(digest_buf, ds.phis_simplified);
            push_u32(digest_buf, ds.dead_insts_removed);
        }

        /* Verify SSA structural invariants STILL hold after optimization! */
        ssa::DomInfo dom_post = ssa::compute_dominators_and_frontiers(tc.fn);
        if (!ssa::verify_ssa(tc.fn, dom_post)) return 0xDEAD000300000000ULL | ci;

        /* 5. Out-of-SSA deconstruction (critical-edge splitting + cycle-breaking copies) */
        ssa::DeconstructStats dcs = ssa::deconstruct_ssa(tc.fn);
        total_cycle_breaks += dcs.cycle_breaks;

        push_u32(digest_buf, cs.phis_inserted);
        push_u32(digest_buf, cs.ssa_versions);
        push_u32(digest_buf, dcs.critical_edges_split);
        push_u32(digest_buf, dcs.phi_copies_emitted);
        push_u32(digest_buf, dcs.cycle_breaks);

        /* 6. Semantic equivalence check: optimized CFG must match unoptimized CFG bit-for-bit! */
        for (uint32_t t = 0; t < 3; t++) {
            ssa::ExecResult after = ssa::interpret_function(tc.fn, tc.inputs[t], tc.nparams);
            if (!after.ok) return 0xDEAD000400000000ULL | (ci << 4) | t;
            if (after.ret_val != before[t].ret_val || after.mem_hash != before[t].mem_hash) {
                return 0xDEAD000500000000ULL | (ci << 4) | t;
            }
            push_u64(digest_buf, static_cast<uint64_t>(after.ret_val));
            push_u64(digest_buf, after.mem_hash);
        }

        /* 7. Serialize final optimized deconstructed CFG */
        ssa::serialize_function(tc.fn, digest_buf);
    }

    /* Sanity assertions that every optimization pass genuinely did substantive work */
    if (total_phis < 40 || total_const_folded < 15 || total_br_folded < 5 ||
        total_dead_removed < 10 || total_cycle_breaks < 2) {
        return 0xDEAD000600000000ULL;
    }

    return XXH64(digest_buf.data_, digest_buf.size(), 0x55AC1702026ULL);
}
