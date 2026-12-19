#ifndef OFFLINE_DSU_HPP
#define OFFLINE_DSU_HPP

#include <stdint.h>
#include <stddef.h>

extern "C" {
void slab_reset(void);
int32_t guard_timeline_event(int32_t u, int32_t v, int32_t n, int32_t l, int32_t r);
void slab_store_results(int32_t dst_off, int32_t src_m0, int32_t bytes);
uint64_t slab_digest(int32_t used_bytes);
}

struct EdgeInterval {
    int32_t u;
    int32_t v;
    int32_t l;
    int32_t r;
};

struct TimeQuery {
    int32_t t;
    int32_t u;
    int32_t v;
    int32_t qid;
};

struct QueryAnswer {
    uint32_t connected;
    uint32_t comp_count;
    uint32_t sz_u;
    uint32_t sz_v;
};

struct RollbackOp {
    int32_t small_root;
    int32_t large_root;
    int32_t prev_sz_large;
};

class RollbackDSU {
public:
    void init(int32_t n, int32_t max_ops);
    int32_t find_root(int32_t x) const;
    int32_t snapshot() const { return top_; }
    bool unite(int32_t u, int32_t v);
    void rollback(int32_t snap);
    int32_t comp_count() const { return comps_; }
    int32_t comp_size(int32_t x) const { return sz_[find_root(x)]; }

private:
    int32_t n_ = 0;
    int32_t comps_ = 0;
    int32_t top_ = 0;
    int32_t *parent_ = nullptr;
    int32_t *sz_ = nullptr;
    RollbackOp *history_ = nullptr;
};

class TimeSegTree {
public:
    void init(int32_t n_verts, int32_t n_time, int32_t max_intervals);
    void add_interval(int32_t l, int32_t r, int32_t u, int32_t v);
    void solve(const TimeQuery *queries, int32_t n_queries, QueryAnswer *out_answers);

private:
    void push_node(int32_t node, int32_t nl, int32_t nr, int32_t ql, int32_t qr, int32_t u, int32_t v);
    void dfs(int32_t node, int32_t nl, int32_t nr, QueryAnswer *out_answers);

    int32_t n_verts_ = 0;
    int32_t n_time_ = 0;
    RollbackDSU dsu_;

    int32_t *head_ = nullptr;
    int32_t *next_ = nullptr;
    int32_t *edge_u_ = nullptr;
    int32_t *edge_v_ = nullptr;
    int32_t pool_cnt_ = 0;
    int32_t pool_cap_ = 0;

    int32_t *q_head_ = nullptr;
    int32_t *q_next_ = nullptr;
    const TimeQuery *queries_ = nullptr;
};

uint64_t simd_hash_answers(const QueryAnswer *ans, int32_t count);

#endif
