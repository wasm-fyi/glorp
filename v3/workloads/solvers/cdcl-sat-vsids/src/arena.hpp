#pragma once
#include <stdint.h>
#include "types.hpp"
#include "vec.hpp"

namespace sat {

// Compact 32-bit word-aligned clause stored inside ClauseArena.
// Header is 3 words (12 bytes) + size words of literals.
struct Clause {
    uint32_t header;     // bit0: learnt, bit1: deleted, bit2: relocated, bits 3..15: lbd, bits 16..31: size
    float activity;      // clause activity (used for reduceDB eviction)
    uint32_t extra;      // abstraction mask (or forwarding CRef when relocated)
    Lit lits[1];         // flexible array of `size()` literals

    bool learnt() const { return (header & 1u) != 0u; }
    bool deleted() const { return (header & 2u) != 0u; }
    bool relocated() const { return (header & 4u) != 0u; }
    uint32_t lbd() const { return (header >> 3) & 0x1FFFu; }
    uint32_t size() const { return header >> 16; }

    void set_deleted(bool d) {
        if (d) header |= 2u;
        else header &= ~2u;
    }

    void set_lbd(uint32_t v) {
        if (v > 0x1FFFu) v = 0x1FFFu;
        header = (header & ~(0x1FFFu << 3)) | (v << 3);
    }

    void set_size(uint32_t s) {
        header = (header & 0xFFFFu) | (s << 16);
    }

    void relocate(CRef dst) {
        header |= 4u;
        extra = dst;
    }

    CRef relocation() const { return extra; }
    uint32_t abstraction() const { return extra; }

    void calc_abstraction() {
        uint32_t abs = 0u;
        uint32_t n = size();
        for (uint32_t i = 0; i < n; ++i) {
            abs |= 1u << (static_cast<uint32_t>(lits[i].var()) & 31u);
        }
        extra = abs;
    }

    Lit& operator[](uint32_t i) { return lits[i]; }
    const Lit& operator[](uint32_t i) const { return lits[i]; }
};

class ClauseArena {
public:
    ClauseArena();

    void reset(uint32_t initial_words = 16384u);
    CRef alloc(const Lit* lits, uint32_t n, bool learnt, uint32_t lbd);
    void free_clause(CRef cr);

    Clause& operator[](CRef cr) {
        return *reinterpret_cast<Clause*>(words_.data() + cr);
    }
    const Clause& operator[](CRef cr) const {
        return *reinterpret_cast<const Clause*>(words_.data() + cr);
    }

    uint32_t size_words() const { return words_.size(); }
    uint32_t wasted_words() const { return wasted_; }

    // Relocate a single clause into `dst` arena (or return already-relocated CRef).
    void reloc(CRef& cr, ClauseArena& dst);
    void swap_with(ClauseArena& other);

    static constexpr uint32_t words_for(uint32_t n) {
        return 3u + n;
    }

private:
    Vec<uint32_t> words_;
    uint32_t wasted_;
};

} // namespace sat
