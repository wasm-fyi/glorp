#include "heap.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace beam {

static inline uint32_t bin_payload_words(uint32_t bit_len) {
    uint32_t bytes = (bit_len + 7u) >> 3;
    return (bytes + 7u) >> 3;
}

static uint32_t box_total_words(uint64_t hdr) {
    BoxSubtag sub = box_subtag(hdr);
    uint64_t val = box_hdr_val(hdr);
    switch (sub) {
        case SUB_TUPLE:   return 1u + static_cast<uint32_t>(val);
        case SUB_BINARY:  return 1u + bin_payload_words(static_cast<uint32_t>(val));
        case SUB_SUBBIN:  return 4u;
        case SUB_MATCH:   return 4u;
        case SUB_CLOSURE: return 3u + static_cast<uint32_t>(val);
        default:          return 1u;
    }
}

void ProcHeap::init(uint32_t words) {
    cap_words = words;
    from_space = static_cast<uint64_t*>(glorp_malloc(words * sizeof(uint64_t)));
    to_space = static_cast<uint64_t*>(glorp_malloc(words * sizeof(uint64_t)));
    hp = 0;
    gc_count = 0;
}

uint32_t ProcHeap::alloc_raw(uint32_t words) {
    uint32_t off = hp;
    hp += words;
    return off;
}

bool ProcHeap::ensure_words(uint32_t needed, Term* roots, uint32_t num_roots) {
    if (hp + needed <= cap_words) return true;
    collect_garbage(roots, num_roots);
    if (hp + needed <= cap_words) return true;
    uint32_t new_cap = cap_words * 2u;
    while (new_cap < hp + needed) new_cap *= 2u;
    uint64_t* nf = static_cast<uint64_t*>(glorp_malloc(new_cap * sizeof(uint64_t)));
    uint64_t* nt = static_cast<uint64_t*>(glorp_malloc(new_cap * sizeof(uint64_t)));
    memcpy(nf, from_space, hp * sizeof(uint64_t));
    glorp_free(from_space);
    glorp_free(to_space);
    from_space = nf;
    to_space = nt;
    cap_words = new_cap;
    return true;
}

Term ProcHeap::alloc_cons(Term head, Term tail) {
    uint32_t w = alloc_raw(2u);
    from_space[w] = head;
    from_space[w + 1u] = tail;
    return make_cons(w);
}

Term ProcHeap::alloc_tuple(uint32_t arity) {
    uint32_t w = alloc_raw(1u + arity);
    from_space[w] = make_box_hdr(arity, SUB_TUPLE);
    for (uint32_t i = 0; i < arity; ++i) from_space[w + 1u + i] = TERM_NIL;
    return make_box(w);
}

Term ProcHeap::alloc_binary(uint32_t bit_len) {
    uint32_t pw = bin_payload_words(bit_len);
    uint32_t w = alloc_raw(1u + pw);
    from_space[w] = make_box_hdr(bit_len, SUB_BINARY);
    for (uint32_t i = 0; i < pw; ++i) from_space[w + 1u + i] = 0ULL;
    return make_box(w);
}

Term ProcHeap::alloc_subbin(Term orig_bin, uint32_t bit_off, uint32_t bit_len) {
    uint32_t w = alloc_raw(4u);
    from_space[w] = make_box_hdr(0ULL, SUB_SUBBIN);
    from_space[w + 1u] = orig_bin;
    from_space[w + 2u] = bit_off;
    from_space[w + 3u] = bit_len;
    return make_box(w);
}

Term ProcHeap::alloc_match(Term bin_term, uint32_t cur_bit, uint32_t end_bit) {
    uint32_t w = alloc_raw(4u);
    from_space[w] = make_box_hdr(0ULL, SUB_MATCH);
    from_space[w + 1u] = bin_term;
    from_space[w + 2u] = cur_bit;
    from_space[w + 3u] = end_bit;
    return make_box(w);
}

Term ProcHeap::alloc_closure(uint32_t entry_ip, uint32_t arity, uint32_t num_free) {
    uint32_t w = alloc_raw(3u + num_free);
    from_space[w] = make_box_hdr(num_free, SUB_CLOSURE);
    from_space[w + 1u] = entry_ip;
    from_space[w + 2u] = arity;
    for (uint32_t i = 0; i < num_free; ++i) from_space[w + 3u + i] = TERM_NIL;
    return make_box(w);
}

static Term cheney_copy(uint64_t* from, uint64_t* to, uint32_t& alloc, Term t) {
    if (is_cons(t)) {
        uint32_t off = heap_off(t);
        uint64_t w0 = from[off];
        if ((w0 & 7ULL) == TAG_FWD_CONS) {
            return make_cons(static_cast<uint32_t>(w0 >> 3));
        }
        uint32_t dst_off = alloc;
        alloc += 2u;
        to[dst_off] = w0;
        to[dst_off + 1u] = from[off + 1u];
        from[off] = (static_cast<uint64_t>(dst_off) << 3) | TAG_FWD_CONS;
        return make_cons(dst_off);
    }
    if (is_box(t)) {
        uint32_t off = heap_off(t);
        uint64_t hdr = from[off];
        if ((hdr & 7ULL) == HDR_BOX_MARKER && box_subtag(hdr) == SUB_FORWARD) {
            return make_box(static_cast<uint32_t>(box_hdr_val(hdr)));
        }
        uint32_t total = box_total_words(hdr);
        uint32_t dst_off = alloc;
        alloc += total;
        for (uint32_t i = 0; i < total; ++i) {
            to[dst_off + i] = from[off + i];
        }
        from[off] = make_box_hdr(dst_off, SUB_FORWARD);
        return make_box(dst_off);
    }
    return t;
}

void ProcHeap::collect_garbage(Term* roots, uint32_t num_roots) {
    uint32_t alloc = 0;
    for (uint32_t i = 0; i < num_roots; ++i) {
        roots[i] = cheney_copy(from_space, to_space, alloc, roots[i]);
    }
    uint32_t scan = 0;
    while (scan < alloc) {
        uint64_t w = to_space[scan];
        if ((w & 7ULL) == HDR_BOX_MARKER) {
            BoxSubtag sub = box_subtag(w);
            uint32_t total = box_total_words(w);
            if (sub == SUB_TUPLE) {
                uint32_t arity = static_cast<uint32_t>(box_hdr_val(w));
                for (uint32_t i = 0; i < arity; ++i) {
                    to_space[scan + 1u + i] = cheney_copy(from_space, to_space, alloc, to_space[scan + 1u + i]);
                }
            } else if (sub == SUB_SUBBIN || sub == SUB_MATCH) {
                to_space[scan + 1u] = cheney_copy(from_space, to_space, alloc, to_space[scan + 1u]);
            } else if (sub == SUB_CLOSURE) {
                uint32_t nf = static_cast<uint32_t>(box_hdr_val(w));
                for (uint32_t i = 0; i < nf; ++i) {
                    to_space[scan + 3u + i] = cheney_copy(from_space, to_space, alloc, to_space[scan + 3u + i]);
                }
            }
            scan += total;
        } else {
            to_space[scan] = cheney_copy(from_space, to_space, alloc, to_space[scan]);
            to_space[scan + 1u] = cheney_copy(from_space, to_space, alloc, to_space[scan + 1u]);
            scan += 2u;
        }
    }
    uint64_t* tmp = from_space;
    from_space = to_space;
    to_space = tmp;
    hp = alloc;
    gc_count++;
}

static uint32_t measure_term_words(const ProcHeap& src, Term t) {
    uint32_t sum = 0;
    while (is_cons(t)) {
        uint32_t off = heap_off(t);
        sum += 2u + measure_term_words(src, src.from_space[off]);
        t = src.from_space[off + 1u];
    }
    if (!is_box(t)) return sum;
    uint32_t off = heap_off(t);
    uint64_t hdr = src.from_space[off];
    BoxSubtag sub = box_subtag(hdr);
    if (sub == SUB_TUPLE) {
        uint32_t arity = static_cast<uint32_t>(box_hdr_val(hdr));
        sum += 1u + arity;
        for (uint32_t i = 0; i < arity; ++i) sum += measure_term_words(src, src.from_space[off + 1u + i]);
    } else if (sub == SUB_BINARY) {
        uint32_t bl = static_cast<uint32_t>(box_hdr_val(hdr));
        sum += 1u + bin_payload_words(bl);
    } else if (sub == SUB_SUBBIN) {
        sum += 4u + measure_term_words(src, src.from_space[off + 1u]);
    } else if (sub == SUB_CLOSURE) {
        uint32_t nf = static_cast<uint32_t>(box_hdr_val(hdr));
        sum += 3u + nf;
        for (uint32_t i = 0; i < nf; ++i) sum += measure_term_words(src, src.from_space[off + 3u + i]);
    }
    return sum;
}

static Term deep_copy_inner(ProcHeap& dst, const ProcHeap& src, Term t) {
    if (!is_cons(t) && !is_box(t)) return t;
    if (is_cons(t)) {
        uint32_t off = heap_off(t);
        Term h = deep_copy_inner(dst, src, src.from_space[off]);
        Term tail = deep_copy_inner(dst, src, src.from_space[off + 1u]);
        return dst.alloc_cons(h, tail);
    }
    uint32_t off = heap_off(t);
    uint64_t hdr = src.from_space[off];
    BoxSubtag sub = box_subtag(hdr);
    if (sub == SUB_TUPLE) {
        uint32_t arity = static_cast<uint32_t>(box_hdr_val(hdr));
        Term tup = dst.alloc_tuple(arity);
        for (uint32_t i = 0; i < arity; ++i) {
            dst.set_tuple_elem(tup, i, deep_copy_inner(dst, src, src.from_space[off + 1u + i]));
        }
        return tup;
    }
    if (sub == SUB_BINARY) {
        uint32_t bit_len = static_cast<uint32_t>(box_hdr_val(hdr));
        uint32_t pw = bin_payload_words(bit_len);
        Term nb = dst.alloc_binary(bit_len);
        uint64_t* dp = dst.ptr(nb) + 1;
        const uint64_t* sp = src.from_space + off + 1;
        for (uint32_t i = 0; i < pw; ++i) dp[i] = sp[i];
        return nb;
    }
    if (sub == SUB_SUBBIN) {
        Term orig = deep_copy_inner(dst, src, src.from_space[off + 1u]);
        return dst.alloc_subbin(orig, static_cast<uint32_t>(src.from_space[off + 2u]), static_cast<uint32_t>(src.from_space[off + 3u]));
    }
    if (sub == SUB_CLOSURE) {
        uint32_t nf = static_cast<uint32_t>(box_hdr_val(hdr));
        Term cl = dst.alloc_closure(static_cast<uint32_t>(src.from_space[off + 1u]), static_cast<uint32_t>(src.from_space[off + 2u]), nf);
        uint64_t* cp = dst.ptr(cl);
        for (uint32_t i = 0; i < nf; ++i) {
            cp[3u + i] = deep_copy_inner(dst, src, src.from_space[off + 3u + i]);
        }
        return cl;
    }
    return TERM_NIL;
}

Term deep_copy_term(ProcHeap& dst, const ProcHeap& src, Term t, Term* dst_roots, uint32_t num_dst_roots) {
    if (!is_cons(t) && !is_box(t)) return t;
    uint32_t needed = measure_term_words(src, t);
    dst.ensure_words(needed + 4u, dst_roots, num_dst_roots);
    return deep_copy_inner(dst, src, t);
}

bool terms_equal(const ProcHeap& h1, Term a, const ProcHeap& h2, Term b) {
    if (&h1 == &h2 && a == b) return true;
    if ((a & 7ULL) != (b & 7ULL)) return false;
    if (!is_cons(a) && !is_box(a)) return a == b;
    if (is_cons(a)) {
        uint32_t oa = heap_off(a), ob = heap_off(b);
        return terms_equal(h1, h1.from_space[oa], h2, h2.from_space[ob]) &&
               terms_equal(h1, h1.from_space[oa + 1u], h2, h2.from_space[ob + 1u]);
    }
    uint32_t oa = heap_off(a), ob = heap_off(b);
    uint64_t ha = h1.from_space[oa], hb = h2.from_space[ob];
    if (box_subtag(ha) != box_subtag(hb)) return false;
    BoxSubtag sub = box_subtag(ha);
    if (sub == SUB_TUPLE) {
        uint32_t ar = static_cast<uint32_t>(box_hdr_val(ha));
        if (ar != static_cast<uint32_t>(box_hdr_val(hb))) return false;
        for (uint32_t i = 0; i < ar; ++i) {
            if (!terms_equal(h1, h1.from_space[oa + 1u + i], h2, h2.from_space[ob + 1u + i])) return false;
        }
        return true;
    }
    if (sub == SUB_BINARY) {
        uint32_t bl = static_cast<uint32_t>(box_hdr_val(ha));
        if (bl != static_cast<uint32_t>(box_hdr_val(hb))) return false;
        uint32_t bytes = (bl + 7u) >> 3;
        const uint8_t* pa = reinterpret_cast<const uint8_t*>(h1.from_space + oa + 1u);
        const uint8_t* pb = reinterpret_cast<const uint8_t*>(h2.from_space + ob + 1u);
        for (uint32_t i = 0; i < bytes; ++i) {
            if (pa[i] != pb[i]) return false;
        }
        return true;
    }
    return false;
}

uint64_t hash_term(const ProcHeap& h, Term t, uint64_t seed) {
    auto mix = [&](uint64_t v) {
        seed ^= v;
        seed *= 1099511628211ULL;
    };
    if (!is_cons(t) && !is_box(t)) {
        mix(t);
        return seed;
    }
    if (is_cons(t)) {
        uint32_t off = heap_off(t);
        mix(0xC045ULL);
        seed = hash_term(h, h.from_space[off], seed);
        seed = hash_term(h, h.from_space[off + 1u], seed);
        return seed;
    }
    uint32_t off = heap_off(t);
    uint64_t hdr = h.from_space[off];
    BoxSubtag sub = box_subtag(hdr);
    mix(static_cast<uint64_t>(sub));
    if (sub == SUB_TUPLE) {
        uint32_t ar = static_cast<uint32_t>(box_hdr_val(hdr));
        mix(ar);
        for (uint32_t i = 0; i < ar; ++i) {
            seed = hash_term(h, h.from_space[off + 1u + i], seed);
        }
    } else if (sub == SUB_BINARY) {
        uint32_t bl = static_cast<uint32_t>(box_hdr_val(hdr));
        mix(bl);
        uint32_t bytes = (bl + 7u) >> 3;
        const uint8_t* p = reinterpret_cast<const uint8_t*>(h.from_space + off + 1u);
        for (uint32_t i = 0; i < bytes; ++i) mix(p[i]);
    } else if (sub == SUB_SUBBIN) {
        uint32_t bit_off = static_cast<uint32_t>(h.from_space[off + 2u]);
        uint32_t bit_len = static_cast<uint32_t>(h.from_space[off + 3u]);
        mix(bit_off);
        mix(bit_len);
        seed = hash_term(h, h.from_space[off + 1u], seed);
    }
    return seed;
}

} // namespace beam
