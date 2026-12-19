#include "arena.hpp"

namespace sat {

ClauseArena::ClauseArena() : wasted_(0u) {}

void ClauseArena::reset(uint32_t initial_words) {
    words_.clear();
    words_.reserve(initial_words);
    wasted_ = 0u;
}

CRef ClauseArena::alloc(const Lit* lits, uint32_t n, bool learnt, uint32_t lbd) {
    uint32_t need = words_for(n);
    CRef cr = words_.size();
    words_.resize(cr + need);
    Clause& c = (*this)[cr];
    uint32_t clamped_lbd = lbd > 0x1FFFu ? 0x1FFFu : lbd;
    c.header = (learnt ? 1u : 0u) | (clamped_lbd << 3) | (n << 16);
    c.activity = 0.0f;
    c.extra = 0u;
    for (uint32_t i = 0; i < n; ++i) {
        c.lits[i] = lits[i];
    }
    c.calc_abstraction();
    return cr;
}

void ClauseArena::free_clause(CRef cr) {
    Clause& c = (*this)[cr];
    if (!c.deleted()) {
        c.set_deleted(true);
        wasted_ += words_for(c.size());
    }
}

void ClauseArena::reloc(CRef& cr, ClauseArena& dst) {
    Clause& c = (*this)[cr];
    if (c.relocated()) {
        cr = c.relocation();
        return;
    }
    uint32_t n = c.size();
    CRef new_cr = dst.alloc(c.lits, n, c.learnt(), c.lbd());
    Clause& nc = dst[new_cr];
    nc.activity = c.activity;
    c.relocate(new_cr);
    cr = new_cr;
}

void ClauseArena::swap_with(ClauseArena& other) {
    Vec<uint32_t> tmp = static_cast<Vec<uint32_t>&&>(words_);
    words_ = static_cast<Vec<uint32_t>&&>(other.words_);
    other.words_ = static_cast<Vec<uint32_t>&&>(tmp);
    uint32_t tw = wasted_;
    wasted_ = other.wasted_;
    other.wasted_ = tw;
}

} // namespace sat
