#include "bitstar.h"
#include "glorp_shim.h"

#define XXH_INLINE_ALL
#define XXH_NO_XXH3
#include "xxhash.h"

static double cspace_measure(const RobotEnv *env) {
    double vol = 1.0;
    for (int i = 0; i < BIT_DOF; i++) {
        vol *= (env->q_max[i] - env->q_min[i]);
    }
    return vol;
}

/* Compute theoretical BIT* RGG radius for d = 6 */
static double compute_rgg_radius(const BITStarPlanner *p, int32_t q_count) {
    if (q_count < 2) return 4.0;
    const double zeta6 = 5.167712780049970;
    const double eta = 1.35; /* rewiring factor > 1.0 */
    double vol_c = cspace_measure(p->env);
    double vol_phs = phs_measure(p->c_best, p->sampler.c_min);
    double vol = vol_phs < vol_c ? vol_phs : vol_c;

    double term = (1.0 + 1.0 / (double)BIT_DOF) * (vol / zeta6) * (log((double)q_count) / (double)q_count);
    double r = 2.0 * eta * pow(term, 1.0 / (double)BIT_DOF);
    if (r < 0.85) r = 0.85;
    if (r > 3.60) r = 3.60;
    return r;
}

static void tree_detach_child(BITStarPlanner *p, int32_t child_id) {
    int32_t par = p->states[child_id].parent;
    if (par < 0) return;
    int32_t *cur = &p->states[par].first_child;
    while (*cur >= 0) {
        if (*cur == child_id) {
            *cur = p->states[child_id].next_sibling;
            p->states[child_id].next_sibling = -1;
            p->states[child_id].parent = -1;
            return;
        }
        cur = &p->states[*cur].next_sibling;
    }
}

static void tree_attach_child(BITStarPlanner *p, int32_t par_id, int32_t child_id) {
    p->states[child_id].parent = par_id;
    p->states[child_id].next_sibling = p->states[par_id].first_child;
    p->states[par_id].first_child = child_id;
}

/* Propagate cost-to-come g_T improvement down descendants after rewiring */
static void propagate_cost_down(BITStarPlanner *p, int32_t root_id, int32_t batch_id) {
    int32_t stack[256];
    int32_t sp = 0;
    stack[sp++] = root_id;
    while (sp > 0) {
        int32_t u = stack[--sp];
        int32_t ch = p->states[u].first_child;
        while (ch >= 0) {
            double edge_c = cfg_dist(&p->states[u].cfg, &p->states[ch].cfg);
            double new_g = p->states[u].g_t + edge_c;
            if (new_g + 1e-9 < p->states[ch].g_t) {
                p->states[ch].g_t = new_g;
                if (ch == p->goal_id && new_g < p->c_best) {
                    p->c_best = new_g;
                }
                if (new_g + p->states[ch].h_hat < p->c_best) {
                    gc_vqueue_push(ch, new_g, p->states[ch].h_hat, batch_id);
                }
                if (sp < 256) stack[sp++] = ch;
            }
            ch = p->states[ch].next_sibling;
        }
    }
}

/* Expand best vertex v from Q_V: enqueue promising outgoing implicit RGG edges into GC Q_E */
static void expand_vertex(BITStarPlanner *p, int32_t vid, int32_t batch_id) {
    RGGState *v = &p->states[vid];
    if (v->pruned || !v->in_tree) return;
    if (v->g_t + v->h_hat >= p->c_best) return;

    const bool was_expanded = (v->expanded != 0);
    v->expanded = 1;

    for (int32_t xid = 0; xid < p->state_count; xid++) {
        if (xid == vid) continue;
        RGGState *x = &p->states[xid];
        if (x->pruned) continue;

        /* If v was already expanded in an earlier batch, only inspect newly sampled unconnected states */
        if (was_expanded && x->in_tree) continue;
        if (was_expanded && x->batch_id < batch_id) continue;
        if (x->parent == vid) continue;

        double c_hat = cfg_dist(&v->cfg, &x->cfg);
        if (c_hat > p->r_rgg) continue;

        /* Admissible lower-bound cost-to-come filter */
        double g_hat_v = cfg_dist(&p->states[p->start_id].cfg, &v->cfg);
        if (g_hat_v + c_hat + x->h_hat >= p->c_best) continue;

        double k1 = v->g_t + c_hat;
        if (x->in_tree && k1 + 1e-9 >= x->g_t) continue;

        double k0 = k1 + x->h_hat;
        if (k0 >= p->c_best) continue;

        gc_equeue_push(vid, xid, k0, k1, v->g_t, batch_id);
    }
}

/* Prune samples and vertices whose admissible f_hat >= c_best */
static void prune_graph(BITStarPlanner *p) {
    if (p->c_best >= BIT_INF * 0.5) return;
    for (int32_t i = 0; i < p->state_count; i++) {
        if (i == p->start_id || i == p->goal_id) continue;
        RGGState *st = &p->states[i];
        if (st->pruned) continue;
        double g_hat = cfg_dist(&p->states[p->start_id].cfg, &st->cfg);
        if (g_hat + st->h_hat >= p->c_best - 1e-9) {
            if (!st->in_tree || st->first_child < 0) {
                if (st->in_tree) {
                    tree_detach_child(p, i);
                    st->in_tree = 0;
                }
                st->pruned = 1;
                p->total_pruned++;
            }
        }
    }
    p->total_pruned += gc_prune_queues(p->c_best);
}

uint64_t bitstar_solve_scenario(int32_t scenario_id) {
    RobotEnv env;
    Config6 start, goal;
    env_build_scenario(&env, scenario_id, &start, &goal);

    BITStarPlanner p;
    p.env = &env;
    p.states = (RGGState *)glorp_malloc((size_t)BIT_MAX_STATES * sizeof(RGGState));
    if (!p.states) return 0ULL;

    phs_init(&p.sampler, &start, &goal, 0xB1757A2000000001ULL + (uint64_t)scenario_id * 0x9E3779B97F4A7C15ULL);
    gc_bitstar_reset(BIT_VQUEUE_CAP, BIT_EQUEUE_CAP);

    p.state_count = 0;
    p.c_best = BIT_INF;
    p.total_ccd_checks = 0;
    p.total_rewires = 0;
    p.total_pruned = 0;

    /* State 0 = start (in tree), State 1 = goal (unconnected target sample) */
    p.start_id = 0;
    p.goal_id = 1;

    p.states[0].cfg = start;
    p.states[0].g_t = 0.0;
    p.states[0].h_hat = cfg_dist(&start, &goal);
    p.states[0].parent = -1;
    p.states[0].batch_id = 0;
    p.states[0].in_tree = 1;
    p.states[0].expanded = 0;
    p.states[0].pruned = 0;
    p.states[0].is_goal = 0;
    p.states[0].first_child = -1;
    p.states[0].next_sibling = -1;

    p.states[1].cfg = goal;
    p.states[1].g_t = BIT_INF;
    p.states[1].h_hat = 0.0;
    p.states[1].parent = -1;
    p.states[1].batch_id = 0;
    p.states[1].in_tree = 0;
    p.states[1].expanded = 0;
    p.states[1].pruned = 0;
    p.states[1].is_goal = 1;
    p.states[1].first_child = -1;
    p.states[1].next_sibling = -1;

    p.state_count = 2;

    for (int32_t batch = 0; batch < BIT_MAX_BATCHES; batch++) {
        /* 1. Prune suboptimal samples/queues from previous batch */
        prune_graph(&p);

        /* 2. Add new informed batch of collision-free states inside PHS */
        int32_t added = 0;
        for (int32_t k = 0; k < BIT_BATCH_SIZE && p.state_count < BIT_MAX_STATES; k++) {
            Config6 sample_cfg;
            if (phs_sample(&p.sampler, &env, p.c_best, &sample_cfg)) {
                int32_t id = p.state_count++;
                RGGState *st = &p.states[id];
                st->cfg = sample_cfg;
                st->g_t = BIT_INF;
                st->h_hat = cfg_dist(&sample_cfg, &goal);
                st->parent = -1;
                st->batch_id = batch;
                st->in_tree = 0;
                st->expanded = 0;
                st->pruned = 0;
                st->is_goal = 0;
                st->first_child = -1;
                st->next_sibling = -1;
                added++;
            }
        }

        /* 3. Recompute implicit RGG connection radius and enqueue all live tree vertices into Q_V */
        int32_t active_q = 0;
        for (int32_t i = 0; i < p.state_count; i++) {
            if (!p.states[i].pruned) active_q++;
        }
        p.r_rgg = compute_rgg_radius(&p, active_q);

        for (int32_t i = 0; i < p.state_count; i++) {
            RGGState *st = &p.states[i];
            if (st->in_tree && !st->pruned && (st->g_t + st->h_hat < p.c_best)) {
                gc_vqueue_push(i, st->g_t, st->h_hat, batch);
            }
        }

        /* 4. Anytime A*-style batch search over GC queues Q_V and Q_E */
        int32_t step_budget = 650;
        while (step_budget-- > 0) {
            double best_v = gc_vqueue_peek_key();
            double best_e = gc_equeue_peek_k0();
            double best_any = best_v < best_e ? best_v : best_e;

            /* Batch termination condition: neither queue can improve c_best */
            if (best_any >= p.c_best - 1e-9) break;

            if (best_v <= best_e) {
                int32_t vid = gc_vqueue_pop();
                if (vid < 0) break;
                expand_vertex(&p, vid, batch);
            } else {
                int32_t pair[2];
                if (!gc_equeue_pop(pair)) break;
                int32_t vm = pair[0];
                int32_t xm = pair[1];
                RGGState *v = &p.states[vm];
                RGGState *x = &p.states[xm];
                if (v->pruned || x->pruned || !v->in_tree) continue;

                double c_hat = cfg_dist(&v->cfg, &x->cfg);
                if (v->g_t + c_hat + x->h_hat >= p.c_best) continue;
                if (x->in_tree && v->g_t + c_hat + 1e-9 >= x->g_t) continue;

                /* Lazy continuous collision detection (CCD) */
                if (!robot_edge_valid(&env, &v->cfg, &x->cfg, &p.total_ccd_checks)) {
                    continue;
                }

                double true_cost = c_hat;
                if (v->g_t + true_cost + x->h_hat >= p.c_best) continue;
                if (x->in_tree && v->g_t + true_cost + 1e-9 >= x->g_t) continue;

                if (x->in_tree) {
                    tree_detach_child(&p, xm);
                    p.total_rewires++;
                } else {
                    x->in_tree = 1;
                    x->expanded = 0;
                }
                tree_attach_child(&p, vm, xm);
                x->g_t = v->g_t + true_cost;

                if (xm == p.goal_id && x->g_t < p.c_best) {
                    p.c_best = x->g_t;
                }

                gc_vqueue_push(xm, x->g_t, x->h_hat, batch);
                propagate_cost_down(&p, xm, batch);
            }
        }

        double rec_cost = p.c_best < BIT_INF * 0.5 ? p.c_best : 99.9999;
        p.batch_costs[batch] = rec_cost;
        gc_record_batch(batch, added, p.r_rgg, rec_cost);
    }

    /* Extract and hash final solution trajectory + anytime cost curve + GC state */
    int64_t summary[64];
    int32_t sc = 0;
    for (int32_t b = 0; b < BIT_MAX_BATCHES; b++) {
        summary[sc++] = (int64_t)floor(p.batch_costs[b] * 100000.0 + 0.5);
    }
    summary[sc++] = (int64_t)p.total_ccd_checks;
    summary[sc++] = (int64_t)p.total_rewires;
    summary[sc++] = (int64_t)p.total_pruned;

    int32_t path_len = 0;
    int32_t cur = p.goal_id;
    int32_t guard = 0;
    while (cur >= 0 && guard < 32 && sc < 60) {
        for (int d = 0; d < 2 && sc < 60; d++) {
            summary[sc++] = (int64_t)floor(p.states[cur].cfg.q[d] * 10000.0 + 0.5);
        }
        cur = p.states[cur].parent;
        path_len++;
        guard++;
    }
    summary[sc++] = (int64_t)path_len;

    uint64_t h_c = XXH64(summary, (size_t)sc * sizeof(int64_t), 0xB1757A2ULL + (uint64_t)scenario_id);
    uint64_t h_gc = gc_bitstar_digest();

    uint64_t combined = glorp_fnv1a64_init();
    combined = glorp_fnv1a64_u64(combined, h_c);
    combined = glorp_fnv1a64_u64(combined, h_gc);
    return combined;
}
