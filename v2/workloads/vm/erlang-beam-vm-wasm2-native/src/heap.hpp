#pragma once
#include "term.hpp"

namespace beam {

struct ProcHeap {
    uint64_t* from_space;
    uint64_t* to_space;
    uint32_t  cap_words;
    uint32_t  hp;
    uint32_t  gc_count;

    void init(uint32_t words);
    bool ensure_words(uint32_t needed, Term* roots, uint32_t num_roots);
    uint32_t alloc_raw(uint32_t words);

    Term alloc_cons(Term head, Term tail);
    Term alloc_tuple(uint32_t arity);
    Term alloc_binary(uint32_t bit_len);
    Term alloc_subbin(Term orig_bin, uint32_t bit_off, uint32_t bit_len);
    Term alloc_match(Term bin_term, uint32_t cur_bit, uint32_t end_bit);
    Term alloc_closure(uint32_t entry_ip, uint32_t arity, uint32_t num_free);

    uint64_t* ptr(Term t) const { return from_space + heap_off(t); }

    bool is_tuple(Term t) const {
        return is_box(t) && box_subtag(from_space[heap_off(t)]) == SUB_TUPLE;
    }
    bool is_binary(Term t) const {
        if (!is_box(t)) return false;
        BoxSubtag s = box_subtag(from_space[heap_off(t)]);
        return s == SUB_BINARY || s == SUB_SUBBIN;
    }
    bool is_closure(Term t) const {
        return is_box(t) && box_subtag(from_space[heap_off(t)]) == SUB_CLOSURE;
    }

    uint32_t tuple_arity(Term t) const {
        return static_cast<uint32_t>(box_hdr_val(from_space[heap_off(t)]));
    }
    Term tuple_elem(Term t, uint32_t idx) const {
        return from_space[heap_off(t) + 1 + idx];
    }
    void set_tuple_elem(Term t, uint32_t idx, Term val) {
        from_space[heap_off(t) + 1 + idx] = val;
    }

    void collect_garbage(Term* roots, uint32_t num_roots);
};

Term deep_copy_term(ProcHeap& dst, const ProcHeap& src, Term t, Term* dst_roots, uint32_t num_dst_roots);
bool terms_equal(const ProcHeap& h1, Term a, const ProcHeap& h2, Term b);
uint64_t hash_term(const ProcHeap& h, Term t, uint64_t seed);

} // namespace beam
