#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"
#include "cfg.hpp"
#include "dom.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

namespace {

uint64_t hash_dom_info(uint64_t acc, const dom::CFG &cfg, const dom::DominatorInfo &di) {
    uint32_t n = cfg.num_nodes();
    for (uint32_t u = 0; u < n; ++u) {
        acc = glorp_fnv1a64_u64(acc, di.idom(u));
        acc = glorp_fnv1a64_u64(acc, (static_cast<uint64_t>(di.tin(u)) << 32) | di.tout(u));
        const dom::Bitset &df = di.dominance_frontier(u);
        for (uint32_t w = 0; w < df.num_words(); ++w) {
            acc = glorp_fnv1a64_u64(acc, df.word(w));
        }
    }
    return acc;
}

// Irreducible CFG (two-entry loop) + diamond + nested loop textbook test
bool verify_textbook_cfgs(uint64_t &acc) {
    // 1. Classic Cooper-Harvey-Kennedy Figure 4 / irreducible two-entry loop
    dom::CFG irred(6, 0);
    irred.add_edge(0, 1);
    irred.add_edge(0, 2);
    irred.add_edge(1, 3);
    irred.add_edge(2, 3);
    irred.add_edge(3, 4);
    irred.add_edge(4, 1); // back-edge into 1
    irred.add_edge(3, 5);
    irred.add_edge(4, 2); // cross-edge into 2 (makes {1,2,3,4} irreducible!)
    irred.build_rpo();

    dom::DominatorInfo di1(irred);
    di1.compute();
    if (!di1.self_verify()) return false;
    // idom(3) must be 0 in this irreducible graph!
    if (di1.idom(3) != 0 || di1.idom(5) != 3) return false;
    acc = hash_dom_info(acc, irred, di1);

    // 2. Post-dominator pass on reversed CFG with virtual exit
    dom::CFG *rev = irred.build_reversed_with_virtual_exit();
    dom::DominatorInfo pdom(*rev);
    pdom.compute();
    if (!pdom.self_verify()) {
        delete rev;
        return false;
    }
    acc = hash_dom_info(acc, *rev, pdom);
    delete rev;
    return true;
}

// Generates a realistic procedural multi-loop CFG with forward branches, switches, and back-edges
dom::CFG *build_procedural_cfg(uint32_t n, uint64_t &rng) {
    dom::CFG *cfg = new dom::CFG(n, 0);
    for (uint32_t u = 0; u + 1 < n; ++u) {
        // Backbone forward edge ensures connectivity
        cfg->add_edge(u, u + 1);

        // Conditional branch / switch jump forward
        uint64_t r1 = glorp_splitmix64(&rng);
        if ((r1 & 3U) != 0 && u + 2 < n) {
            uint32_t span = 2U + static_cast<uint32_t>((r1 >> 8) % 7U);
            uint32_t tgt = u + span < n ? u + span : n - 1U;
            cfg->add_edge(u, tgt);
        }

        // Loop back-edges & irreducible cross-edges
        uint64_t r2 = glorp_splitmix64(&rng);
        if (u > 3 && (r2 % 5U) == 0) {
            uint32_t back = 1U + static_cast<uint32_t>((r2 >> 16) % 12U);
            uint32_t hdr = u > back ? u - back : 0U;
            cfg->add_edge(u, hdr);
        }
    }
    cfg->build_rpo();
    return cfg;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = glorp_fnv1a64_init();
    if (!verify_textbook_cfgs(acc)) {
        return 0xDEAD0001ULL;
    }

    uint64_t rng = 0x434F4F504552484BULL;
    for (uint32_t round = 0; round < 20; ++round) {
        uint32_t n = 40U + (round * 6U);
        dom::CFG *cfg = build_procedural_cfg(n, rng);

        dom::DominatorInfo di(*cfg);
        di.compute();
        if (!di.self_verify()) {
            delete cfg;
            return 0xDEAD0002ULL ^ round;
        }
        acc = hash_dom_info(acc, *cfg, di);

        // Compute iterated dominance frontier DF+(seeds) for simulated SSA variable defs
        dom::Bitset seeds(n);
        dom::Bitset idf(n);
        for (uint32_t k = 0; k < 5; ++k) {
            uint32_t s = static_cast<uint32_t>(glorp_splitmix64(&rng) % n);
            seeds.set(s);
        }
        di.iterated_dominance_frontier(seeds, idf);
        for (uint32_t w = 0; w < idf.num_words(); ++w) {
            acc = glorp_fnv1a64_u64(acc, idf.word(w));
        }

        // Also run post-dominators on reversed CFG with virtual exit
        dom::CFG *rev = cfg->build_reversed_with_virtual_exit();
        dom::DominatorInfo pdom(*rev);
        pdom.compute();
        if (!pdom.self_verify()) {
            delete rev;
            delete cfg;
            return 0xDEAD0003ULL ^ round;
        }
        acc = hash_dom_info(acc, *rev, pdom);

        delete rev;
        delete cfg;
    }

    return acc;
}
