module branch_and_bound;

import mem;
import mip_types;
import dual_simplex;
import presolve_probe;
import heuristics;

// --------------------------------------------------------------------------
// Best-first min-heap node pool
// --------------------------------------------------------------------------
fn void heap_init(mip_types::MipWorkspace* ws) {
    ws.pq.size = 0;
    ws.pq.free_top = mip_types::MAX_NODES;
    for (int i = 0; i < mip_types::MAX_NODES; i++) {
        ws.pq.free_stack[i] = mip_types::MAX_NODES - 1 - i;
        ws.nodes[i].active = 0;
    }
}

fn int pool_alloc(mip_types::MipWorkspace* ws) {
    if (ws.pq.free_top <= 0) return -1;
    ws.pq.free_top--;
    int id = ws.pq.free_stack[ws.pq.free_top];
    ws.nodes[id].active = 1;
    return id;
}

fn void pool_free(mip_types::MipWorkspace* ws, int id) {
    if (id < 0 || id >= mip_types::MAX_NODES) return;
    ws.nodes[id].active = 0;
    ws.pq.free_stack[ws.pq.free_top] = id;
    ws.pq.free_top++;
}

fn void heap_push(mip_types::MipWorkspace* ws, int node_id) {
    if (ws.pq.size >= mip_types::MAX_HEAP) {
        pool_free(ws, node_id);
        return;
    }
    int idx = ws.pq.size;
    ws.pq.heap[idx] = node_id;
    ws.pq.size++;

    while (idx > 0) {
        int parent = (idx - 1) >> 1;
        int cur_id = ws.pq.heap[idx];
        int par_id = ws.pq.heap[parent];
        if (ws.nodes[cur_id].lower_bound < ws.nodes[par_id].lower_bound) {
            ws.pq.heap[idx] = par_id;
            ws.pq.heap[parent] = cur_id;
            idx = parent;
        } else {
            break;
        }
    }
}

fn int heap_pop(mip_types::MipWorkspace* ws) {
    if (ws.pq.size <= 0) return -1;
    int top_id = ws.pq.heap[0];
    ws.pq.size--;
    if (ws.pq.size > 0) {
        ws.pq.heap[0] = ws.pq.heap[ws.pq.size];
        int idx = 0;
        while (true) {
            int l = (idx << 1) + 1;
            int r = l + 1;
            int smallest = idx;
            if (l < ws.pq.size &&
                ws.nodes[ws.pq.heap[l]].lower_bound < ws.nodes[ws.pq.heap[smallest]].lower_bound) {
                smallest = l;
            }
            if (r < ws.pq.size &&
                ws.nodes[ws.pq.heap[r]].lower_bound < ws.nodes[ws.pq.heap[smallest]].lower_bound) {
                smallest = r;
            }
            if (smallest == idx) break;
            int tmp = ws.pq.heap[idx];
            ws.pq.heap[idx] = ws.pq.heap[smallest];
            ws.pq.heap[smallest] = tmp;
            idx = smallest;
        }
    }
    return top_id;
}

fn double heap_min_bound(mip_types::MipWorkspace* ws) {
    if (ws.pq.size <= 0) return ws.has_incumbent ? ws.best_obj : mip_types::INF_BOUND;
    return ws.nodes[ws.pq.heap[0]].lower_bound;
}

// --------------------------------------------------------------------------
// Pseudocost tracking & Strong Branching candidate selection
// --------------------------------------------------------------------------
fn void pcost_init(mip_types::Pseudocosts* pc) {
    for (int j = 0; j < mip_types::MAX_VARS; j++) {
        pc.down_sum[j] = 0.0;
        pc.up_sum[j] = 0.0;
        pc.down_cnt[j] = 0;
        pc.up_cnt[j] = 0;
    }
    pc.avg_down = 1.0;
    pc.avg_up = 1.0;
}

fn void pcost_update(mip_types::Pseudocosts* pc, int j, int dir, double delta_obj, double frac_dist) {
    if (frac_dist < 1.0e-5) return;
    double gain = delta_obj / frac_dist;
    if (gain < 0.0) gain = 0.0;
    if (dir == 0) {
        pc.down_sum[j] += gain;
        pc.down_cnt[j]++;
    } else {
        pc.up_sum[j] += gain;
        pc.up_cnt[j]++;
    }
    double sd = 0.0;
    int cd = 0;
    double su = 0.0;
    int cu = 0;
    for (int k = 0; k < mip_types::MAX_VARS; k++) {
        if (pc.down_cnt[k] > 0) {
            sd += pc.down_sum[k] / (double)pc.down_cnt[k];
            cd++;
        }
        if (pc.up_cnt[k] > 0) {
            su += pc.up_sum[k] / (double)pc.up_cnt[k];
            cu++;
        }
    }
    if (cd > 0) pc.avg_down = sd / (double)cd;
    if (cu > 0) pc.avg_up = su / (double)cu;
}

// Warm-started strong branching probe for variable `var` in direction `dir` (0 -> ub=0, 1 -> lb=1)
fn double strong_branch_probe(
    mip_types::MipWorkspace* ws,
    mip_types::DualSimplex* base_lp,
    int var_idx,
    int dir,
    int* out_infeas
) {
    mip_types::DualSimplex* plp = &ws.probe_lp;
    *plp = *base_lp;
    plp.total_pivots = 0;

    if (dir == 0) {
        plp.ub[var_idx] = 0.0;
    } else {
        plp.lb[var_idx] = 1.0;
    }

    int st = dual_simplex::lp_solve_dual(plp, &ws.prob, 28);
    ws.stats.total_lp_pivots += plp.total_pivots;
    ws.stats.strong_branch_probes++;

    if (st == mip_types::LP_INFEASIBLE) {
        *out_infeas = 1;
        return 1.0e6;
    }
    *out_infeas = 0;
    double delta = plp.obj_val - base_lp.obj_val;
    return delta > 0.0 ? delta : 0.0;
}

// Select branching variable using Reliable Pseudocost / Strong Branching (Achterberg product score).
// Returns variable index, or -1 if LP solution is integral.
// Also outputs preferred first-branch direction (0 or 1) for plunging.
fn int select_branch_variable(
    mip_types::MipWorkspace* ws,
    mip_types::DualSimplex* lp,
    int depth,
    int* out_pref_dir
) {
    int nv = ws.prob.n_vars;
    int[mip_types::MAX_VARS] cands;
    int n_cands = 0;

    for (int j = 0; j < nv; j++) {
        double v = lp.x[j];
        double f = v - mem::floor_f64(v);
        if (f > mip_types::INT_TOL && f < 1.0 - mip_types::INT_TOL) {
            cands[n_cands++] = j;
        }
    }
    if (n_cands == 0) return -1;

    // Perform strong branching initialization on up to 6 uninitialized candidates near root
    int sb_budget = (depth <= 4) ? 6 : 2;
    int sb_done = 0;

    int best_var = cands[0];
    double best_score = -1.0;
    int best_pref = 0;

    for (int ci = 0; ci < n_cands; ci++) {
        int j = cands[ci];
        double v = lp.x[j];
        double f_down = v - mem::floor_f64(v);
        double f_up = 1.0 - f_down;

        double d_down = 0.0;
        double d_up = 0.0;

        bool need_sb = (ws.pcost.down_cnt[j] < 2 || ws.pcost.up_cnt[j] < 2);
        if (need_sb && sb_done < sb_budget) {
            int inf0 = 0;
            int inf1 = 0;
            d_down = strong_branch_probe(ws, lp, j, 0, &inf0);
            d_up = strong_branch_probe(ws, lp, j, 1, &inf1);
            sb_done++;

            if (!inf0) pcost_update(&ws.pcost, j, 0, d_down, f_down);
            if (!inf1) pcost_update(&ws.pcost, j, 1, d_up, f_up);

            // Immediate big bonus if one branch proves infeasible
            if (inf0 || inf1) {
                *out_pref_dir = inf0 ? 1 : 0;
                return j;
            }
        } else {
            double psi_d = (ws.pcost.down_cnt[j] > 0)
                ? (ws.pcost.down_sum[j] / (double)ws.pcost.down_cnt[j])
                : ws.pcost.avg_down;
            double psi_u = (ws.pcost.up_cnt[j] > 0)
                ? (ws.pcost.up_sum[j] / (double)ws.pcost.up_cnt[j])
                : ws.pcost.avg_up;
            d_down = psi_d * f_down;
            d_up = psi_u * f_up;
        }

        // Achterberg product score: max(d-, eps) * max(d+, eps)
        double a = mem::max_f64(d_down, 1.0e-4);
        double b = mem::max_f64(d_up, 1.0e-4);
        double score = a * b + 1.0e-5 * (a + b);

        if (score > best_score) {
            best_score = score;
            best_var = j;
            // Plunge toward the branch with smaller expected objective degradation
            best_pref = (d_up < d_down) ? 1 : 0;
        }
    }

    *out_pref_dir = best_pref;
    return best_var;
}

// --------------------------------------------------------------------------
// Main Branch-and-Bound Solver
// --------------------------------------------------------------------------
fn void solve_mip(mip_types::MipWorkspace* ws, int max_nodes) {
    mip_types::MipProblem* prob = &ws.prob;
    int nv = prob.n_vars;

    // Reset solver stats & state
    ws.stats = {};
    ws.has_incumbent = 0;
    ws.best_obj = mip_types::INF_BOUND;
    ws.best_bound = -mip_types::INF_BOUND;
    ws.rng_state = 0x517CC1B727220A95;
    pcost_init(&ws.pcost);
    heap_init(ws);

    for (int j = 0; j < nv; j++) {
        ws.root_lb[j] = (char)mem::round_i64(prob.orig_lb[j]);
        ws.root_ub[j] = (char)mem::round_i64(prob.orig_ub[j]);
    }

    // 1. Root Probing & Bound Tightening
    if (!presolve_probe::root_probing(ws, &ws.root_lb[0], &ws.root_ub[0])) {
        ws.stats.optimal_proved = 1;
        return;
    }

    // 2. Solve Root LP Relaxation via Dual Simplex
    dual_simplex::lp_load_problem(&ws.lp, prob);
    for (int j = 0; j < nv; j++) {
        ws.lp.lb[j] = (double)ws.root_lb[j];
        ws.lp.ub[j] = (double)ws.root_ub[j];
    }
    ws.lp.total_pivots = 0;
    dual_simplex::lp_init_dual_feasible_basis(&ws.lp, prob);
    int root_st = dual_simplex::lp_solve_dual(&ws.lp, prob, 400);
    ws.stats.total_lp_pivots += ws.lp.total_pivots;
    ws.lp.total_pivots = 0;

    if (root_st != mip_types::LP_OPTIMAL) {
        ws.stats.optimal_proved = 1;
        return;
    }

    ws.best_bound = ws.lp.obj_val;

    // Check if root LP solution is already integer feasible
    double root_obj = 0.0;
    if (presolve_probe::verify_integer_solution(prob, &ws.lp.x[0], &root_obj)) {
        heuristics::record_incumbent(ws, &ws.lp.x[0], root_obj);
        ws.stats.optimal_proved = 1;
        ws.stats.nodes_processed = 1;
        return;
    }

    // 3. Run Feasibility Pump Heuristic at Root to find an early strong incumbent
    heuristics::run_feasibility_pump(ws, &ws.lp.x[0], 14);

    // Push root node into B&B heap
    int root_id = pool_alloc(ws);
    dual_simplex::lp_save_snapshot(&ws.lp, prob, &ws.nodes[root_id].snap);
    ws.nodes[root_id].lower_bound = ws.lp.obj_val;
    ws.nodes[root_id].depth = 0;
    ws.nodes[root_id].parent_branch_var = -1;
    ws.nodes[root_id].parent_branch_dir = 0;
    heap_push(ws, root_id);

    // 4. Hybrid Best-First / Plunging Branch-and-Bound Loop
    int plunge_node = -1;
    int plunge_steps = 0;
    double parent_obj = ws.lp.obj_val;
    double parent_frac = 0.5;

    while (ws.stats.nodes_processed < max_nodes) {
        int cur_id = -1;
        int from_plunge = 0;

        if (plunge_node >= 0 && plunge_steps < 12) {
            cur_id = plunge_node;
            plunge_node = -1;
            from_plunge = 1;
            plunge_steps++;
        } else {
            if (plunge_node >= 0) {
                heap_push(ws, plunge_node);
                plunge_node = -1;
            }
            cur_id = heap_pop(ws);
            plunge_steps = 0;
        }

        if (cur_id < 0) {
            ws.stats.optimal_proved = 1;
            break;
        }

        mip_types::BbNode cur = ws.nodes[cur_id];
        pool_free(ws, cur_id);

        // Bound cutoff check before LP solve
        if (ws.has_incumbent && cur.lower_bound >= ws.best_obj - 1.0e-5) {
            ws.stats.nodes_pruned_bound++;
            continue;
        }

        ws.stats.nodes_processed++;

        // Local bound propagation on node's 0-1 bounds
        int local_fixes = 0;
        if (!presolve_probe::propagate_bounds(prob, &cur.snap.var_lb[0], &cur.snap.var_ub[0], &local_fixes)) {
            ws.stats.nodes_pruned_infeas++;
            continue;
        }

        // Warm-start Dual Simplex:
        // If plunging directly from immediate parent, ws.lp already holds the parent's B^-1!
        // Just update tightened bounds on ws.lp and pivot directly!
        if (from_plunge) {
            for (int j = 0; j < nv; j++) {
                ws.lp.lb[j] = (double)cur.snap.var_lb[j];
                ws.lp.ub[j] = (double)cur.snap.var_ub[j];
            }
        } else {
            dual_simplex::lp_restore_snapshot(&ws.lp, prob, &cur.snap);
        }

        ws.lp.total_pivots = 0;
        int lp_st = dual_simplex::lp_solve_dual(&ws.lp, prob, 250);
        ws.stats.total_lp_pivots += ws.lp.total_pivots;
        ws.lp.total_pivots = 0;

        if (lp_st == mip_types::LP_INFEASIBLE) {
            ws.stats.nodes_pruned_infeas++;
            continue;
        }
        if (lp_st != mip_types::LP_OPTIMAL) {
            // Fallback clean solve from scratch basis if numerical/iter limit hit
            dual_simplex::lp_init_dual_feasible_basis(&ws.lp, prob);
            lp_st = dual_simplex::lp_solve_dual(&ws.lp, prob, 400);
            ws.stats.total_lp_pivots += ws.lp.total_pivots;
            ws.lp.total_pivots = 0;
            if (lp_st != mip_types::LP_OPTIMAL) {
                ws.stats.nodes_pruned_infeas++;
                continue;
            }
        }

        double node_lb_val = ws.lp.obj_val;

        // Update pseudocost from actual branch degradation
        if (cur.parent_branch_var >= 0) {
            double delta = node_lb_val - cur.lower_bound;
            if (delta > 0.0) {
                pcost_update(&ws.pcost, cur.parent_branch_var, cur.parent_branch_dir, delta, parent_frac);
            }
        }

        // Prune by bound
        if (ws.has_incumbent && node_lb_val >= ws.best_obj - 1.0e-5) {
            ws.stats.nodes_pruned_bound++;
            continue;
        }

        // Reduced-cost fixing on nonbasic binary variables
        presolve_probe::apply_reduced_cost_fixing(ws, &ws.lp, &cur.snap.var_lb[0], &cur.snap.var_ub[0]);

        // Check integrality / select branch variable
        int pref_dir = 0;
        int bvar = select_branch_variable(ws, &ws.lp, cur.depth, &pref_dir);
        if (bvar < 0) {
            // Integral LP solution -> verify & update incumbent!
            double exact_obj = 0.0;
            if (presolve_probe::verify_integer_solution(prob, &ws.lp.x[0], &exact_obj)) {
                heuristics::record_incumbent(ws, &ws.lp.x[0], exact_obj);
            }
            continue;
        }

        // Create two child nodes: bvar == 0 and bvar == 1
        double bval = ws.lp.x[bvar];
        parent_obj = node_lb_val;
        parent_frac = (pref_dir == 0) ? (bval - mem::floor_f64(bval)) : (1.0 - (bval - mem::floor_f64(bval)));

        mip_types::BasisSnapshot cur_snap;
        dual_simplex::lp_save_snapshot(&ws.lp, prob, &cur_snap);
        for (int j = 0; j < nv; j++) {
            cur_snap.var_lb[j] = cur.snap.var_lb[j];
            cur_snap.var_ub[j] = cur.snap.var_ub[j];
        }

        int other_dir = 1 - pref_dir;

        // Non-preferred child goes into the best-first heap
        int id_other = pool_alloc(ws);
        if (id_other >= 0) {
            ws.nodes[id_other].snap = cur_snap;
            if (other_dir == 0) {
                ws.nodes[id_other].snap.var_ub[bvar] = 0;
            } else {
                ws.nodes[id_other].snap.var_lb[bvar] = 1;
            }
            ws.nodes[id_other].lower_bound = node_lb_val;
            ws.nodes[id_other].depth = cur.depth + 1;
            ws.nodes[id_other].parent_branch_var = bvar;
            ws.nodes[id_other].parent_branch_dir = other_dir;
            heap_push(ws, id_other);
        }

        // Preferred child becomes immediate plunge target (warm-starts directly on ws.lp!)
        int id_pref = pool_alloc(ws);
        if (id_pref >= 0) {
            ws.nodes[id_pref].snap = cur_snap;
            if (pref_dir == 0) {
                ws.nodes[id_pref].snap.var_ub[bvar] = 0;
            } else {
                ws.nodes[id_pref].snap.var_lb[bvar] = 1;
            }
            ws.nodes[id_pref].lower_bound = node_lb_val;
            ws.nodes[id_pref].depth = cur.depth + 1;
            ws.nodes[id_pref].parent_branch_var = bvar;
            ws.nodes[id_pref].parent_branch_dir = pref_dir;
            plunge_node = id_pref;
        }
    }

    // Drain any remaining plunge node into heap to compute tightest dual bound
    if (plunge_node >= 0) {
        heap_push(ws, plunge_node);
        plunge_node = -1;
    }

    if (ws.stats.optimal_proved && ws.has_incumbent) {
        ws.best_bound = ws.best_obj;
    } else {
        double mb = heap_min_bound(ws);
        if (mb > ws.best_bound) ws.best_bound = mb;
        if (ws.has_incumbent && ws.best_bound > ws.best_obj) ws.best_bound = ws.best_obj;
    }
}
