module search;
import tech_tree;
import sim;

const int MAX_PLAN = 48;

struct GoalSpec {
    ushort[tech_tree::NUM_ENTITIES] targets;
    ushort max_workers;
    ushort max_refineries;
    ushort max_barracks;
    ushort max_factories;
    uint node_budget;
}

struct SearchResult {
    uint best_makespan;
    uint nodes_visited;
    uint nodes_pruned;
    uint plan_len;
    char[MAX_PLAN] plan;
    bool valid_replay;
}

struct SearchCtx {
    GoalSpec goal;
    uint best_makespan;
    uint nodes_visited;
    uint nodes_pruned;
    uint best_plan_len;
    char[MAX_PLAN] best_plan;
    char[MAX_PLAN] cur_plan;
    bool need_gas;
    bool[tech_tree::NUM_ENTITIES] relevant;
}

fn bool goal_satisfied(sim::SimState* s, GoalSpec* g) {
    for (int i = 0; i < tech_tree::NUM_ENTITIES; i++) {
        if (s.counts[i] + s.in_prog[i] < g.targets[i]) return false;
    }
    return true;
}

fn uint completion_makespan(sim::SimState* s) {
    uint m = s.time;
    for (int i = 0; i < s.num_events; i++) {
        if (s.events[i].end_time > m) m = s.events[i].end_time;
    }
    return m;
}

fn uint tech_chain_lb(sim::SimState* s, int kind) {
    if (kind < 0) return 0;
    if (s.counts[kind] > 0) return 0;
    if (s.in_prog[kind] > 0) {
        uint rem = sim::earliest_ready_time(s, kind) - s.time;
        return rem;
    }
    tech_tree::EntitySpec sp = tech_tree::SPECS[kind];
    uint r1 = tech_chain_lb(s, sp.prereq1);
    uint r2 = tech_chain_lb(s, sp.prereq2);
    uint rp = tech_chain_lb(s, sp.producer);
    uint dep = r1;
    if (r2 > dep) dep = r2;
    if (rp > dep) dep = rp;
    return dep + sp.build_time;
}

fn uint compute_lower_bound(sim::SimState* s, SearchCtx* ctx) {
    uint max_lb = completion_makespan(s);

    uint rem_m_c = 0;
    uint rem_g_c = 0;
    int rem_supply = 0;
    uint[tech_tree::NUM_ENTITIES] prod_time;

    for (int i = 0; i < tech_tree::NUM_ENTITIES; i++) {
        uint have = (uint)s.counts[i] + (uint)s.in_prog[i];
        uint need = (uint)ctx.goal.targets[i];
        if (need > have) {
            uint diff = need - have;
            tech_tree::EntitySpec sp = tech_tree::SPECS[i];
            rem_m_c += diff * sp.mineral_c;
            rem_g_c += diff * sp.gas_c;
            rem_supply += (int)diff * sp.supply_cost;

            if (sp.producer >= 0) {
                prod_time[sp.producer] += diff * sp.build_time;
            }

            // Tech chain LB for first missing unit
            uint tc = s.time + tech_chain_lb(s, i);
            if (tc > max_lb) max_lb = tc;
        } else if (ctx.relevant[i] && have == 0) {
            uint tc = s.time + tech_chain_lb(s, i);
            if (tc > max_lb) max_lb = tc;
        }
    }

    // Account for missing supply depots if needed
    int avail_supply = (int)s.supply_cap + (int)s.in_prog[tech_tree::ENT_SUPPLY_DEPOT] * 8 - (int)s.supply_used;
    if (rem_supply > avail_supply) {
        int depots_needed = (rem_supply - avail_supply + 7) / 8;
        rem_m_c += (uint)depots_needed * tech_tree::SPECS[tech_tree::ENT_SUPPLY_DEPOT].mineral_c;
    }

    // Resource lower bound using optimistic max worker rates
    if (rem_m_c > s.minerals_c) {
        uint m_def = rem_m_c - s.minerals_c;
        uint opt_mw = (uint)ctx.goal.max_workers;
        uint opt_m_rate = opt_mw * tech_tree::MINERAL_RATE_C;
        if (opt_m_rate > 0) {
            uint t_m = s.time + (m_def + opt_m_rate - 1) / opt_m_rate;
            if (t_m > max_lb) max_lb = t_m;
        }
    }

    if (rem_g_c > s.gas_c) {
        uint g_def = rem_g_c - s.gas_c;
        uint max_gw = (uint)ctx.goal.max_refineries * 3;
        if (max_gw == 0) max_gw = 3;
        uint opt_g_rate = max_gw * tech_tree::GAS_RATE_C;
        uint t_g = s.time + (g_def + opt_g_rate - 1) / opt_g_rate;
        if (t_g > max_lb) max_lb = t_g;
    }

    // Producer slot bottleneck lower bound
    for (int p = 0; p < tech_tree::NUM_ENTITIES; p++) {
        if (prod_time[p] > 0) {
            uint max_p = (uint)s.counts[p] + (uint)s.in_prog[p];
            if (p == tech_tree::ENT_BARRACKS && ctx.goal.max_barracks > max_p) max_p = ctx.goal.max_barracks;
            if (p == tech_tree::ENT_FACTORY && ctx.goal.max_factories > max_p) max_p = ctx.goal.max_factories;
            if (max_p == 0) max_p = 1;
            uint t_p = s.time + (prod_time[p] + max_p - 1) / max_p;
            if (t_p > max_lb) max_lb = t_p;
        }
    }

    return max_lb;
}

fn int action_priority(sim::SimState* s, SearchCtx* ctx, int act) {
    if (act == tech_tree::ACT_MOVE_TO_GAS) {
        if (!ctx.need_gas) return -1000;
        if (s.gas_workers == 0) return 90;
        return 45;
    }
    tech_tree::EntitySpec sp = tech_tree::SPECS[act];
    uint have = (uint)s.counts[act] + (uint)s.in_prog[act];
    if (ctx.goal.targets[act] > have) {
        return sp.is_building ? 85 : 80;
    }
    if (act == tech_tree::ENT_REFINERY) {
        return (ctx.need_gas && have == 0) ? 92 : -1000;
    }
    if (act == tech_tree::ENT_SUPPLY_DEPOT) {
        int free_sup = (int)s.supply_cap + (int)s.in_prog[tech_tree::ENT_SUPPLY_DEPOT] * 8 - (int)s.supply_used;
        if (free_sup <= 2) return 95;
        if (free_sup <= 4) return 60;
        return -1000;
    }
    if (act == tech_tree::ENT_SCV) {
        if (have < ctx.goal.max_workers) return 75;
        return -1000;
    }
    if (ctx.relevant[act]) {
        if (have == 0) return 88;
        if (act == tech_tree::ENT_BARRACKS && have < ctx.goal.max_barracks) return 65;
        if (act == tech_tree::ENT_FACTORY && have < ctx.goal.max_factories) return 65;
    }
    return -1000;
}

fn void dfs_bnb(sim::SimState* s, SearchCtx* ctx, int depth) {
    if (ctx.nodes_visited >= ctx.goal.node_budget) return;
    ctx.nodes_visited++;

    if (goal_satisfied(s, &ctx.goal)) {
        uint mk = completion_makespan(s);
        if (mk < ctx.best_makespan) {
            ctx.best_makespan = mk;
            ctx.best_plan_len = (uint)depth;
            for (int i = 0; i < depth; i++) {
                ctx.best_plan[i] = ctx.cur_plan[i];
            }
        }
        return;
    }

    if (depth >= MAX_PLAN) return;

    uint lb = compute_lower_bound(s, ctx);
    if (lb >= ctx.best_makespan) {
        ctx.nodes_pruned++;
        return;
    }

    // Generate & order candidate actions
    int[tech_tree::NUM_ACTIONS] cands;
    int[tech_tree::NUM_ACTIONS] scores;
    uint[tech_tree::NUM_ACTIONS] times;
    int nc = 0;

    for (int act = 0; act < tech_tree::NUM_ACTIONS; act++) {
        int prio = action_priority(s, ctx, act);
        if (prio < -500) continue;
        uint t = sim::earliest_action_time(s, act);
        if (t >= ctx.best_makespan) continue;

        cands[nc] = act;
        times[nc] = t;
        // Favor high priority and earlier start time
        scores[nc] = prio * 16 - (int)(t - s.time);
        nc++;
    }

    // Insertion sort descending by score
    for (int i = 1; i < nc; i++) {
        int ca = cands[i];
        int cs = scores[i];
        uint ct = times[i];
        int j = i - 1;
        while (j >= 0 && scores[j] < cs) {
            cands[j + 1] = cands[j];
            scores[j + 1] = scores[j];
            times[j + 1] = times[j];
            j--;
        }
        cands[j + 1] = ca;
        scores[j + 1] = cs;
        times[j + 1] = ct;
    }

    for (int i = 0; i < nc; i++) {
        if (ctx.nodes_visited >= ctx.goal.node_budget) break;
        sim::SimState next_s = *s;
        if (!sim::apply_action(&next_s, cands[i])) continue;
        if (next_s.time >= ctx.best_makespan) {
            ctx.nodes_pruned++;
            continue;
        }
        ctx.cur_plan[depth] = (char)cands[i];
        dfs_bnb(&next_s, ctx, depth + 1);
    }
}

fn void mark_relevant(SearchCtx* ctx, int kind) {
    if (kind < 0 || ctx.relevant[kind]) return;
    ctx.relevant[kind] = true;
    tech_tree::EntitySpec sp = tech_tree::SPECS[kind];
    if (sp.gas_c > 0) ctx.need_gas = true;
    mark_relevant(ctx, sp.prereq1);
    mark_relevant(ctx, sp.prereq2);
    mark_relevant(ctx, sp.producer);
}

fn SearchResult solve_build_order(GoalSpec goal) {
    SearchCtx ctx;
    ctx.goal = goal;
    ctx.best_makespan = tech_tree::INF_TIME;
    ctx.nodes_visited = 0;
    ctx.nodes_pruned = 0;
    ctx.best_plan_len = 0;
    ctx.need_gas = false;

    for (int i = 0; i < tech_tree::NUM_ENTITIES; i++) {
        if (goal.targets[i] > 0) {
            mark_relevant(&ctx, i);
        }
    }

    sim::SimState init_s = sim::make_initial_state();
    dfs_bnb(&init_s, &ctx, 0);

    SearchResult res;
    res.best_makespan = ctx.best_makespan;
    res.nodes_visited = ctx.nodes_visited;
    res.nodes_pruned = ctx.nodes_pruned;
    res.plan_len = ctx.best_plan_len;
    for (uint i = 0; i < ctx.best_plan_len; i++) {
        res.plan[i] = ctx.best_plan[i];
    }

    // Verify replay from initial state
    sim::SimState ver = sim::make_initial_state();
    bool ok = ctx.best_makespan < tech_tree::INF_TIME;
    for (uint i = 0; i < res.plan_len && ok; i++) {
        if (!sim::apply_action(&ver, (int)res.plan[i])) {
            ok = false;
        }
    }
    if (ok) {
        uint mk = sim::finish_all_events(&ver);
        if (mk != res.best_makespan || !goal_satisfied(&ver, &goal)) {
            ok = false;
        }
    }
    res.valid_replay = ok;
    return res;
}
