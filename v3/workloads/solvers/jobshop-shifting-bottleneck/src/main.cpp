#include "jssp.hpp"

namespace {

static bool verify_schedule_feasible(
    const jssp::Instance &inst,
    const int32_t seq[jssp::MAX_MACH][jssp::MAX_JOBS],
    int32_t expected_makespan,
    jssp::DisjunctiveGraph &g)
{
    jssp::init_graph(g, inst);
    for (int32_t m = 0; m < inst.num_mach; ++m) {
        g.mach_scheduled[m] = true;
        for (int32_t k = 0; k < g.mach_len[m]; ++k) {
            g.mach_seq[m][k] = seq[m][k];
        }
        jssp::rebuild_machine_links(g, m);
    }
    if (!jssp::eval_longest_paths(g, inst)) return false;
    return g.makespan == expected_makespan;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    jssp_mem_reset();

    jssp::Instance *corpus = (jssp::Instance *)glorp_malloc(sizeof(jssp::Instance) * 8);
    jssp::DisjunctiveGraph *graph = (jssp::DisjunctiveGraph *)glorp_malloc(sizeof(jssp::DisjunctiveGraph));
    jssp::DisjunctiveGraph *verify_graph = (jssp::DisjunctiveGraph *)glorp_malloc(sizeof(jssp::DisjunctiveGraph));
    jssp::TabuResult *tres = (jssp::TabuResult *)glorp_malloc(sizeof(jssp::TabuResult));
    int32_t n_inst = jssp::load_corpus(corpus, 8);

    uint64_t h = glorp_fnv1a64_init();

    for (int32_t idx = 0; idx < n_inst; ++idx) {
        const jssp::Instance &inst = corpus[idx];
        int32_t sb_iters = 0;
        int32_t sb_mk = jssp::run_shifting_bottleneck(*graph, inst, &sb_iters);

        int32_t tabu_budget = (inst.num_ops <= 60) ? 260 : 320;
        jssp::run_n5_tabu(*graph, inst, tabu_budget, *tres);

        if (!verify_schedule_feasible(inst, tres->best_seq, tres->best_makespan, *verify_graph)) {
            return 0xDEAD0001ULL + (uint64_t)idx;
        }

        // Flatten best machine sequence into contiguous buffer and archive in secondary memory
        int32_t flat_seq[jssp::MAX_OPS];
        int32_t wcnt = 0;
        for (int32_t m = 0; m < inst.num_mach; ++m) {
            for (int32_t k = 0; k < inst.mach_cnt[m]; ++k) {
                flat_seq[wcnt++] = tres->best_seq[m][k];
            }
        }
        uint64_t sig = XXH64(flat_seq, (size_t)wcnt * sizeof(int32_t), 0x517cc1b727220a95ULL ^ (uint64_t)idx);
        jssp_archive_push(idx, flat_seq, wcnt, tres->best_makespan, sig);

        if (jssp_archive_verify_exn(idx, tres->best_makespan) != 1) {
            return 0xDEAD0010ULL + (uint64_t)idx;
        }
        // Trigger exception path deliberately with wrong expected makespan to verify try_table/throw
        if (jssp_archive_verify_exn(idx, tres->best_makespan + 1) != 0) {
            return 0xDEAD0020ULL + (uint64_t)idx;
        }

        h = glorp_fnv1a64_u64(h, (uint64_t)idx);
        h = glorp_fnv1a64_u64(h, (uint64_t)sb_mk);
        h = glorp_fnv1a64_u64(h, (uint64_t)sb_iters);
        h = glorp_fnv1a64_u64(h, (uint64_t)tres->best_makespan);
        h = glorp_fnv1a64_u64(h, (uint64_t)tres->improvements);
        h = glorp_fnv1a64_u64(h, (uint64_t)tres->n5_moves_eval);
        h = glorp_fnv1a64_u64(h, sig);
        h = jssp_archive_digest_tail(idx, wcnt, h);
    }

    return h;
}
