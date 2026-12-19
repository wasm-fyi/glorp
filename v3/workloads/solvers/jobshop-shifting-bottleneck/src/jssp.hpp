#pragma once
#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"
#include "xxhash.h"

namespace jssp {

static constexpr int MAX_JOBS = 16;
static constexpr int MAX_MACH = 12;
static constexpr int MAX_OPS  = MAX_JOBS * MAX_MACH; // 192
static constexpr int INF_TIME = 1000000000;

struct Operation {
    int32_t job;
    int32_t step;
    int32_t machine;
    int32_t duration;
};

struct Instance {
    const char *name;
    int32_t num_jobs;
    int32_t num_mach;
    int32_t num_ops;
    int32_t optimal_hint;
    Operation ops[MAX_OPS];
    int32_t job_op[MAX_JOBS][MAX_MACH];   // (job, step) -> op_id
    int32_t mach_ops[MAX_MACH][MAX_JOBS]; // (mach, idx) -> op_id
    int32_t mach_cnt[MAX_MACH];
};

struct DisjunctiveGraph {
    int32_t num_ops;
    int32_t num_jobs;
    int32_t num_mach;
    // Job predecessors / successors (-1 if none)
    int32_t job_pred[MAX_OPS];
    int32_t job_succ[MAX_OPS];
    // Machine sequence per machine (mach_seq[m][pos] = op_id)
    int32_t mach_seq[MAX_MACH][MAX_JOBS];
    int32_t mach_len[MAX_MACH];
    bool    mach_scheduled[MAX_MACH];
    // Disjunctive predecessors / successors (-1 if none)
    int32_t mach_pred[MAX_OPS];
    int32_t mach_succ[MAX_OPS];
    // Longest paths: head r_i (start time), tail q_i (post-op to sink)
    int32_t head[MAX_OPS];
    int32_t tail[MAX_OPS];
    int32_t topo[MAX_OPS];
    int32_t makespan;
};

struct CarlierItem {
    int32_t op_id;
    int32_t r;
    int32_t p;
    int32_t q;
};

struct CarlierSolution {
    int32_t lmax;
    int32_t count;
    int32_t order[MAX_JOBS];
    int32_t nodes_explored;
};

struct TabuResult {
    int32_t init_makespan;
    int32_t best_makespan;
    int32_t iterations;
    int32_t improvements;
    int32_t n5_moves_eval;
    int32_t best_seq[MAX_MACH][MAX_JOBS];
};

// Corpus
int32_t load_corpus(Instance *out_instances, int32_t max_count);

// Carlier 1-machine 1|r_j|L_max exact solver
CarlierSolution solve_carlier_1mach(const CarlierItem *items, int32_t n);

// Disjunctive graph & Adams-Balas Shifting Bottleneck
void init_graph(DisjunctiveGraph &g, const Instance &inst);
void rebuild_machine_links(DisjunctiveGraph &g, int32_t m);
bool eval_longest_paths(DisjunctiveGraph &g, const Instance &inst);
int32_t run_shifting_bottleneck(DisjunctiveGraph &g, const Instance &inst, int32_t *out_sb_iters);

// Nowicki-Smutnicki / Taillard N5 Critical-Block Tabu Search
void run_n5_tabu(DisjunctiveGraph &g, const Instance &inst, int32_t max_iters, TabuResult &res);

} // namespace jssp

extern "C" {
void jssp_mem_reset(void);
void jssp_archive_push(int32_t slot, const int32_t *seq_ptr, int32_t word_count, int32_t makespan, uint64_t sig);
void jssp_archive_load(int32_t slot, int32_t *dst_ptr, int32_t word_count);
int32_t jssp_archive_verify_exn(int32_t slot, int32_t expected_makespan);
uint64_t jssp_archive_digest_tail(int32_t slot, int32_t word_count, uint64_t init_h);
}
