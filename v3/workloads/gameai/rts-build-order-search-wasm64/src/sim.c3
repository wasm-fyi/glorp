module sim;
import tech_tree;

const int MAX_EVENTS = 28;

struct BuildEvent {
    uint end_time;
    int kind;
    int producer;
}

struct SimState {
    uint time;
    uint minerals_c;
    uint gas_c;
    ushort[tech_tree::NUM_ENTITIES] counts;
    ushort[tech_tree::NUM_ENTITIES] in_prog;
    ushort[tech_tree::NUM_ENTITIES] busy_prod;
    ushort mineral_workers;
    ushort gas_workers;
    ushort supply_used;
    ushort supply_cap;
    BuildEvent[MAX_EVENTS] events;
    int num_events;
}

fn SimState make_initial_state() {
    SimState s;
    s.time = 0;
    s.minerals_c = 5000; // 50 starting minerals
    s.gas_c = 0;
    s.counts[tech_tree::ENT_CC] = 1;
    s.counts[tech_tree::ENT_SCV] = 4;
    s.mineral_workers = 4;
    s.gas_workers = 0;
    s.supply_used = 4;
    s.supply_cap = 10;
    s.num_events = 0;
    return s;
}

fn void advance_to(SimState* s, uint target_time) {
    if (target_time <= s.time) return;

    // Step through any events completing at or before target_time in chronological order
    while (true) {
        int next_idx = -1;
        uint next_t = target_time + 1;
        for (int i = 0; i < s.num_events; i++) {
            if (s.events[i].end_time <= target_time && s.events[i].end_time < next_t) {
                next_t = s.events[i].end_time;
                next_idx = i;
            }
        }
        if (next_idx < 0) break;

        uint dt = next_t - s.time;
        if (dt > 0) {
            s.minerals_c += (uint)s.mineral_workers * tech_tree::MINERAL_RATE_C * dt;
            s.gas_c += (uint)s.gas_workers * tech_tree::GAS_RATE_C * dt;
            s.time = next_t;
        }

        BuildEvent ev = s.events[next_idx];
        s.events[next_idx] = s.events[s.num_events - 1];
        s.num_events--;

        s.counts[ev.kind]++;
        s.in_prog[ev.kind]--;
        if (ev.producer >= 0) {
            s.busy_prod[ev.producer]--;
        }
        s.supply_cap += (ushort)tech_tree::SPECS[ev.kind].supply_add;
        if (ev.kind == tech_tree::ENT_SCV) {
            s.mineral_workers++;
        }
    }

    if (target_time > s.time) {
        uint dt = target_time - s.time;
        s.minerals_c += (uint)s.mineral_workers * tech_tree::MINERAL_RATE_C * dt;
        s.gas_c += (uint)s.gas_workers * tech_tree::GAS_RATE_C * dt;
        s.time = target_time;
    }
}

fn uint earliest_ready_time(SimState* s, int kind) {
    if (kind < 0) return s.time;
    if (s.counts[kind] > 0) return s.time;
    uint best = tech_tree::INF_TIME;
    for (int i = 0; i < s.num_events; i++) {
        if (s.events[i].kind == kind && s.events[i].end_time < best) {
            best = s.events[i].end_time;
        }
    }
    return best;
}

fn uint earliest_free_producer(SimState* s, int prod) {
    if (prod < 0) return s.time;
    if (s.counts[prod] > s.busy_prod[prod]) return s.time;

    // Wait for earliest producer construction OR earliest active production event on prod
    uint best = tech_tree::INF_TIME;
    for (int i = 0; i < s.num_events; i++) {
        if (s.events[i].kind == prod && s.events[i].end_time < best) {
            best = s.events[i].end_time;
        }
        if (s.events[i].producer == prod && s.events[i].end_time < best) {
            best = s.events[i].end_time;
        }
    }
    return best;
}

fn uint earliest_supply_time(SimState* s, int supply_needed) {
    if (supply_needed <= 0) return s.time;
    if ((int)s.supply_used + supply_needed <= (int)s.supply_cap) return s.time;

    int deficit = (int)s.supply_used + supply_needed - (int)s.supply_cap;
    // Collect supply-providing events and pick earliest satisfying deficit
    uint best = tech_tree::INF_TIME;
    int gained = 0;
    uint cur_t = s.time;
    while (gained < deficit) {
        uint next_t = tech_tree::INF_TIME;
        int next_add = 0;
        for (int i = 0; i < s.num_events; i++) {
            int add = tech_tree::SPECS[s.events[i].kind].supply_add;
            if (add > 0 && s.events[i].end_time > cur_t && s.events[i].end_time < next_t) {
                next_t = s.events[i].end_time;
                next_add = add;
            }
        }
        if (next_t == tech_tree::INF_TIME) return tech_tree::INF_TIME;
        gained += next_add;
        cur_t = next_t;
        best = next_t;
    }
    return best;
}

fn uint earliest_action_time(SimState* s, int act) {
    if (act == tech_tree::ACT_MOVE_TO_GAS) {
        if (s.mineral_workers <= 1) return tech_tree::INF_TIME;
        uint max_gas = (uint)s.counts[tech_tree::ENT_REFINERY] * 3;
        if ((uint)s.gas_workers < max_gas) return s.time;
        // Wait for an in-progress refinery
        uint ref_t = tech_tree::INF_TIME;
        for (int i = 0; i < s.num_events; i++) {
            if (s.events[i].kind == tech_tree::ENT_REFINERY && s.events[i].end_time < ref_t) {
                ref_t = s.events[i].end_time;
            }
        }
        return ref_t;
    }

    if (s.num_events >= MAX_EVENTS) return tech_tree::INF_TIME;
    tech_tree::EntitySpec sp = tech_tree::SPECS[act];

    uint t_req1 = earliest_ready_time(s, sp.prereq1);
    if (t_req1 == tech_tree::INF_TIME) return tech_tree::INF_TIME;

    uint t_req2 = earliest_ready_time(s, sp.prereq2);
    if (t_req2 == tech_tree::INF_TIME) return tech_tree::INF_TIME;

    uint t_prod = earliest_free_producer(s, sp.producer);
    if (t_prod == tech_tree::INF_TIME) return tech_tree::INF_TIME;

    uint t_sup = earliest_supply_time(s, sp.supply_cost);
    if (t_sup == tech_tree::INF_TIME) return tech_tree::INF_TIME;

    uint min_start = t_req1;
    if (t_req2 > min_start) min_start = t_req2;
    if (t_prod > min_start) min_start = t_prod;
    if (t_sup > min_start) min_start = t_sup;

    // Simulate forward copy to compute exact affordability time accounting for queued SCVs
    SimState tmp = *s;
    advance_to(&tmp, min_start);

    while (tmp.minerals_c < sp.mineral_c || tmp.gas_c < sp.gas_c) {
        uint wait_m = 0;
        if (tmp.minerals_c < sp.mineral_c) {
            if (tmp.mineral_workers == 0) return tech_tree::INF_TIME;
            uint rate_m = (uint)tmp.mineral_workers * tech_tree::MINERAL_RATE_C;
            wait_m = (sp.mineral_c - tmp.minerals_c + rate_m - 1) / rate_m;
        }
        uint wait_g = 0;
        if (tmp.gas_c < sp.gas_c) {
            if (tmp.gas_workers == 0) return tech_tree::INF_TIME;
            uint rate_g = (uint)tmp.gas_workers * tech_tree::GAS_RATE_C;
            wait_g = (sp.gas_c - tmp.gas_c + rate_g - 1) / rate_g;
        }
        uint wait_dt = wait_m > wait_g ? wait_m : wait_g;
        uint target_t = tmp.time + wait_dt;

        // Check if an SCV finishes earlier than target_t (accelerating mineral rate)
        uint next_ev_t = target_t;
        for (int i = 0; i < tmp.num_events; i++) {
            if (tmp.events[i].kind == tech_tree::ENT_SCV && tmp.events[i].end_time < next_ev_t) {
                next_ev_t = tmp.events[i].end_time;
            }
        }
        advance_to(&tmp, next_ev_t);
    }

    return tmp.time;
}

fn bool apply_action(SimState* s, int act) {
    uint t = earliest_action_time(s, act);
    if (t == tech_tree::INF_TIME) return false;
    advance_to(s, t);

    if (act == tech_tree::ACT_MOVE_TO_GAS) {
        if (s.mineral_workers <= 1) return false;
        if ((uint)s.gas_workers >= (uint)s.counts[tech_tree::ENT_REFINERY] * 3) return false;
        s.mineral_workers--;
        s.gas_workers++;
        return true;
    }

    tech_tree::EntitySpec sp = tech_tree::SPECS[act];
    if (s.minerals_c < sp.mineral_c || s.gas_c < sp.gas_c) return false;
    if ((int)s.supply_used + sp.supply_cost > (int)s.supply_cap) return false;
    if (s.num_events >= MAX_EVENTS) return false;

    s.minerals_c -= sp.mineral_c;
    s.gas_c -= sp.gas_c;
    s.supply_used += (ushort)sp.supply_cost;
    s.in_prog[act]++;
    if (sp.producer >= 0) {
        s.busy_prod[sp.producer]++;
    }
    s.events[s.num_events] = (BuildEvent){ s.time + sp.build_time, act, sp.producer };
    s.num_events++;
    return true;
}

fn uint finish_all_events(SimState* s) {
    uint max_t = s.time;
    for (int i = 0; i < s.num_events; i++) {
        if (s.events[i].end_time > max_t) max_t = s.events[i].end_time;
    }
    advance_to(s, max_t);
    return s.time;
}
