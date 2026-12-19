#include "dsu.hpp"
#include "glorp_shim.h"

void RollbackDSU::init(int32_t n, int32_t max_ops) {
    n_ = n;
    comps_ = n;
    top_ = 0;
    parent_ = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(n)));
    sz_ = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(n)));
    history_ = static_cast<RollbackOp *>(glorp_malloc(sizeof(RollbackOp) * static_cast<size_t>(max_ops)));
    for (int32_t i = 0; i < n; ++i) {
        parent_[i] = i;
        sz_[i] = 1;
    }
}

__attribute__((noinline))
static int32_t find_root_tail(const int32_t *parent, int32_t x) {
    int32_t p = parent[x];
    if (p == x) return x;
    __attribute__((musttail)) return find_root_tail(parent, p);
}

int32_t RollbackDSU::find_root(int32_t x) const {
    return find_root_tail(parent_, x);
}

bool RollbackDSU::unite(int32_t u, int32_t v) {
    int32_t ru = find_root(u);
    int32_t rv = find_root(v);
    if (ru == rv) return false;
    if (sz_[ru] < sz_[rv]) {
        int32_t tmp = ru;
        ru = rv;
        rv = tmp;
    }
    history_[top_++] = {rv, ru, sz_[ru]};
    parent_[rv] = ru;
    sz_[ru] += sz_[rv];
    comps_ -= 1;
    return true;
}

void RollbackDSU::rollback(int32_t snap) {
    while (top_ > snap) {
        const RollbackOp op = history_[--top_];
        parent_[op.small_root] = op.small_root;
        sz_[op.large_root] = op.prev_sz_large;
        comps_ += 1;
    }
}
