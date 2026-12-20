#pragma once
#include <stdint.h>

namespace treap {

struct Node {
    uint32_t prio;
    int32_t left;
    int32_t right;
    int32_t sz;
    int64_t val;
    int64_t sum;
    int64_t min_val;
    int64_t lazy_add;
    uint8_t rev;
};

class ImplicitTreap {
public:
    void init(int32_t capacity, uint64_t seed);
    void destroy();

    int32_t size() const;
    void insert_at(int32_t pos, int64_t val);
    void erase_range(int32_t l, int32_t r); // [l, r)
    void range_reverse(int32_t l, int32_t r); // [l, r)
    void range_add(int32_t l, int32_t r, int64_t delta); // [l, r)
    void cyclic_shift(int32_t l, int32_t r, int32_t shift); // rotate [l, r) right by shift
    int64_t range_sum(int32_t l, int32_t r);
    int64_t range_min(int32_t l, int32_t r);
    int64_t get_at(int32_t pos);
    uint64_t hash_inorder();

private:
    Node* nodes_ = nullptr;
    int32_t cap_ = 0;
    int32_t used_ = 0;
    int32_t free_head_ = -1;
    int32_t root_ = -1;
    uint64_t rng_ = 1;

    int32_t alloc_node(int64_t val);
    void free_subtree(int32_t t);
    void push(int32_t t);
    void pull(int32_t t);
    void split(int32_t t, int32_t k, int32_t& l, int32_t& r);
    int32_t merge(int32_t l, int32_t r);
    uint64_t hash_rec(int32_t t, uint64_t h);
};

} // namespace treap
