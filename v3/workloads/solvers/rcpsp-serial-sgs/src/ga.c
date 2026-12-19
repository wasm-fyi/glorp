#include "rcpsp.h"
#include "glorp_shim.h"

static void copy_sched(Schedule *dst, const Schedule *src) {
    *dst = *src;
}

/* Precedence-preserving two-point crossover on topological activity lists */
static void crossover_ox(
    const RCPSPInstance *inst,
    const int *p1,
    const int *p2,
    int *child,
    uint64_t *rng
) {
    int n = inst->n_jobs;
    int q1 = (int)(glorp_splitmix64(rng) % (uint64_t)(n - 2)) + 1;
    int q2 = (int)(glorp_splitmix64(rng) % (uint64_t)(n - q1)) + q1;

    bool used[MAX_JOBS];
    for (int i = 0; i < n; ++i) used[i] = false;

    for (int i = 0; i < q1; ++i) {
        child[i] = p1[i];
        used[p1[i]] = true;
    }

    int pos = q1;
    for (int i = 0; i < n && pos < q2; ++i) {
        int j = p2[i];
        if (!used[j]) {
            child[pos++] = j;
            used[j] = true;
        }
    }

    for (int i = 0; i < n; ++i) {
        int j = p1[i];
        if (!used[j]) {
            child[pos++] = j;
            used[j] = true;
        }
    }
    (void)inst;
}

/* Adjacent precedence-preserving swap mutation */
static void mutate_order(const RCPSPInstance *inst, int *order, uint64_t *rng) {
    int n = inst->n_jobs;
    for (int k = 0; k < 3; ++k) {
        int i = (int)(glorp_splitmix64(rng) % (uint64_t)(n - 3)) + 1;
        int a = order[i];
        int b = order[i + 1];
        bool dep = false;
        for (int s = 0; s < inst->succ_cnt[a]; ++s) {
            if (inst->succs[a][s] == b) {
                dep = true;
                break;
            }
        }
        if (!dep) {
            order[i] = b;
            order[i + 1] = a;
        }
    }
}

static int tournament_pick(const Schedule *pop, int pop_size, uint64_t *rng) {
    int a = (int)(glorp_splitmix64(rng) % (uint64_t)pop_size);
    int b = (int)(glorp_splitmix64(rng) % (uint64_t)pop_size);
    return (pop[a].makespan <= pop[b].makespan) ? a : b;
}

typedef struct {
    const RCPSPInstance *inst;
    Schedule *elite_pop;
    Schedule *div_pop;
    int pop_size;
    Schedule best;
    uint64_t rng;
} GaCtx;

/* Tail-recursive GA generation step using Wasm 3.0 tail-call */
static void ga_step_tail(GaCtx *ctx, int remaining) {
    if (remaining <= 0) return;

    int ps = ctx->pop_size;
    const RCPSPInstance *inst = ctx->inst;

    for (int k = 0; k < ps / 2; ++k) {
        int i1 = tournament_pick(ctx->elite_pop, ps, &ctx->rng);
        int i2 = tournament_pick(ctx->div_pop, ps, &ctx->rng);

        Schedule child;
        crossover_ox(inst, ctx->elite_pop[i1].order, ctx->div_pop[i2].order, child.order, &ctx->rng);
        if ((glorp_splitmix64(&ctx->rng) & 3u) == 0u) {
            mutate_order(inst, child.order, &ctx->rng);
        }
        serial_sgs_decode(inst, &child);
        double_justify(inst, &child);

        if (child.makespan < ctx->best.makespan) {
            copy_sched(&ctx->best, &child);
        }

        // Replace worst in elite_pop if better
        int worst_e = 0;
        for (int i = 1; i < ps; ++i) {
            if (ctx->elite_pop[i].makespan > ctx->elite_pop[worst_e].makespan) {
                worst_e = i;
            }
        }
        if (child.makespan < ctx->elite_pop[worst_e].makespan) {
            copy_sched(&ctx->elite_pop[worst_e], &child);
        } else {
            // Diversity injection into div_pop
            int slot = (int)(glorp_splitmix64(&ctx->rng) % (uint64_t)ps);
            if (child.makespan <= ctx->div_pop[slot].makespan + 2) {
                copy_sched(&ctx->div_pop[slot], &child);
            }
        }
    }

    __attribute__((musttail)) return ga_step_tail(ctx, remaining - 1);
}

Schedule run_bipop_ga(const RCPSPInstance *inst, int pop_size, int generations, uint64_t seed) {
    Schedule *elite_pop = (Schedule *)glorp_calloc((size_t)pop_size, sizeof(Schedule));
    Schedule *div_pop = (Schedule *)glorp_calloc((size_t)pop_size, sizeof(Schedule));
    uint64_t rng = seed;

    Schedule best;
    best.makespan = 1000000000;

    // Seed initial populations with randomized Serial SGS + Parallel SGS hybrids + Double Justification
    for (int i = 0; i < pop_size; ++i) {
        build_topo_order(inst, elite_pop[i].order, &rng);
        serial_sgs_decode(inst, &elite_pop[i]);
        double_justify(inst, &elite_pop[i]);
        if (elite_pop[i].makespan < best.makespan) copy_sched(&best, &elite_pop[i]);

        int prio[MAX_JOBS];
        for (int j = 0; j < inst->n_jobs; ++j) {
            prio[j] = (int)(glorp_splitmix64(&rng) & 0xFFFFu);
        }
        parallel_sgs_decode(inst, prio, &div_pop[i]);
        double_justify(inst, &div_pop[i]);
        if (div_pop[i].makespan < best.makespan) copy_sched(&best, &div_pop[i]);
    }

    GaCtx ctx = {
        .inst = inst,
        .elite_pop = elite_pop,
        .div_pop = div_pop,
        .pop_size = pop_size,
        .best = best,
        .rng = rng,
    };
    ga_step_tail(&ctx, generations);

    glorp_free(elite_pop);
    glorp_free(div_pop);
    return ctx.best;
}
