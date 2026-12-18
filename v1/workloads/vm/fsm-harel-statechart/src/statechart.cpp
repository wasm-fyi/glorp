#include "statechart.hpp"

namespace harel {

void StatechartVM::reset(GuardFn gf, ActionFn af) {
    num_nodes = 0;
    num_trans = 0;
    eq_head = 0;
    eq_tail = 0;
    eq_count = 0;
    trace_hash = 14695981039346656037ULL;
    microsteps = 0;
    transitions_fired = 0;
    guard_cb = gf;
    action_cb = af;
    for (uint32_t i = 0; i < MAX_STATES; ++i) active[i] = false;
    for (uint32_t i = 0; i < MAX_VARS; ++i) vars[i] = 0;
}

int16_t StatechartVM::add_state(int16_t parent, StateKind kind, uint16_t entry_act, uint16_t exit_act) {
    int16_t id = static_cast<int16_t>(num_nodes++);
    StateNode& n = nodes[id];
    n.id = id;
    n.parent = parent;
    n.depth = (parent < 0) ? 0 : static_cast<uint8_t>(nodes[parent].depth + 1);
    n.kind = kind;
    n.initial_child = -1;
    n.last_child = -1;
    n.num_children = 0;
    n.entry_act = entry_act;
    n.exit_act = exit_act;
    if (parent >= 0) {
        StateNode& p = nodes[parent];
        if (p.num_children < MAX_CHILDREN) {
            p.children[p.num_children++] = id;
            if (p.initial_child < 0) p.initial_child = id;
        }
    }
    return id;
}

void StatechartVM::set_initial(int16_t composite, int16_t child) {
    if (composite >= 0 && static_cast<uint32_t>(composite) < num_nodes) {
        nodes[composite].initial_child = child;
    }
}

void StatechartVM::add_transition(int16_t src, int16_t dst, int16_t event_id,
                                  uint16_t guard_id, uint16_t action_id,
                                  TransKind kind, HistoryKind hist) {
    if (num_trans >= MAX_TRANS) return;
    trans[num_trans++] = {src, dst, event_id, guard_id, action_id, kind, hist};
}

void StatechartVM::run_action(uint16_t act_id, const Event& ev) {
    if (act_id != 0) {
        trace_hash ^= act_id;
        trace_hash *= 1099511628211ULL;
        if (action_cb != nullptr) action_cb(*this, act_id, ev);
    }
}

bool StatechartVM::is_descendant(int16_t node, int16_t anc) const {
    int16_t cur = node;
    while (cur >= 0) {
        if (cur == anc) return true;
        cur = nodes[cur].parent;
    }
    return false;
}

int16_t StatechartVM::find_lca(int16_t s, int16_t t, TransKind kind) const {
    if (s == t) {
        return (nodes[s].parent >= 0) ? nodes[s].parent : s;
    }
    int16_t a = s;
    int16_t b = t;
    while (nodes[a].depth > nodes[b].depth) a = nodes[a].parent;
    while (nodes[b].depth > nodes[a].depth) b = nodes[b].parent;
    while (a != b) {
        a = nodes[a].parent;
        b = nodes[b].parent;
    }
    if (kind == TK_EXTERNAL && (a == s || a == t) && nodes[a].parent >= 0) {
        a = nodes[a].parent;
    }
    return a;
}

void StatechartVM::enter_recursive(int16_t s, HistoryKind hk, const Event& ev) {
    if (s < 0 || active[s]) return;
    active[s] = true;
    trace_hash ^= (0xE000ULL | static_cast<uint64_t>(s));
    trace_hash *= 1099511628211ULL;
    run_action(nodes[s].entry_act, ev);

    const StateNode& n = nodes[s];
    if (n.kind == SK_COMPOSITE) {
        int16_t next_c = n.initial_child;
        HistoryKind child_hk = HK_NONE;
        if (hk != HK_NONE && n.last_child >= 0) {
            next_c = n.last_child;
            child_hk = (hk == HK_DEEP) ? HK_DEEP : HK_NONE;
        }
        if (next_c >= 0) enter_recursive(next_c, child_hk, ev);
    } else if (n.kind == SK_PARALLEL) {
        for (uint8_t i = 0; i < n.num_children; ++i) {
            enter_recursive(n.children[i], hk, ev);
        }
    }
}

void StatechartVM::start() {
    if (num_nodes == 0) return;
    Event init_ev{-1, 0};
    enter_recursive(0, HK_NONE, init_ev);
    // Process any initial completion transitions
    process_all(128);
}

void StatechartVM::enqueue_event(int16_t id, int32_t param) {
    if (eq_count >= MAX_EVENTS) return;
    evq[eq_tail] = {id, param};
    eq_tail = (eq_tail + 1u) % MAX_EVENTS;
    eq_count++;
}

void StatechartVM::fire_transition(const Transition& t, const Event& ev) {
    transitions_fired++;
    trace_hash ^= (0xA000ULL | (static_cast<uint64_t>(t.src) << 8) | static_cast<uint64_t>(t.dst));
    trace_hash *= 1099511628211ULL;

    if (t.kind == TK_INTERNAL) {
        run_action(t.action_id, ev);
        return;
    }

    int16_t lca = find_lca(t.src, t.dst, t.kind);

    // Collect all active strict descendants of lca and sort deepest-first
    int16_t to_exit[MAX_STATES];
    uint32_t nx = 0;
    for (uint32_t i = 0; i < num_nodes; ++i) {
        if (!active[i] || static_cast<int16_t>(i) == lca) continue;
        if (is_descendant(static_cast<int16_t>(i), lca)) {
            to_exit[nx++] = static_cast<int16_t>(i);
        }
    }
    // Insertion sort by depth descending (tie-break higher id first)
    for (uint32_t i = 1; i < nx; ++i) {
        int16_t key = to_exit[i];
        int32_t j = static_cast<int32_t>(i) - 1;
        while (j >= 0 && (nodes[to_exit[j]].depth < nodes[key].depth ||
               (nodes[to_exit[j]].depth == nodes[key].depth && to_exit[j] < key))) {
            to_exit[j + 1] = to_exit[j];
            j--;
        }
        to_exit[j + 1] = key;
    }

    for (uint32_t i = 0; i < nx; ++i) {
        int16_t s = to_exit[i];
        int16_t p = nodes[s].parent;
        if (p >= 0 && nodes[p].kind == SK_COMPOSITE) {
            nodes[p].last_child = s;
        }
        run_action(nodes[s].exit_act, ev);
        trace_hash ^= (0xF000ULL | static_cast<uint64_t>(s));
        trace_hash *= 1099511628211ULL;
        active[s] = false;
    }

    run_action(t.action_id, ev);

    // Build entry chain from t.dst up to lca (exclusive)
    int16_t chain[MAX_STATES];
    uint32_t clen = 0;
    int16_t cur = t.dst;
    while (cur >= 0 && cur != lca) {
        chain[clen++] = cur;
        cur = nodes[cur].parent;
    }

    // Enter top-down
    for (int32_t i = static_cast<int32_t>(clen) - 1; i >= 0; --i) {
        int16_t s = chain[i];
        if (!active[s]) {
            active[s] = true;
            trace_hash ^= (0xE000ULL | static_cast<uint64_t>(s));
            trace_hash *= 1099511628211ULL;
            run_action(nodes[s].entry_act, ev);
        }
        if (i > 0) {
            // If s is PARALLEL, enter all sibling regions NOT equal to chain[i-1]
            if (nodes[s].kind == SK_PARALLEL) {
                int16_t next_in_chain = chain[i - 1];
                for (uint8_t c = 0; c < nodes[s].num_children; ++c) {
                    int16_t ch = nodes[s].children[c];
                    if (ch != next_in_chain) {
                        enter_recursive(ch, HK_NONE, ev);
                    }
                }
            }
        } else {
            // Reached t.dst: descend into default or history!
            const StateNode& dn = nodes[s];
            if (dn.kind == SK_COMPOSITE) {
                int16_t child = dn.initial_child;
                HistoryKind child_hk = HK_NONE;
                if (t.history != HK_NONE && dn.last_child >= 0) {
                    child = dn.last_child;
                    child_hk = (t.history == HK_DEEP) ? HK_DEEP : HK_NONE;
                }
                if (child >= 0) enter_recursive(child, child_hk, ev);
            } else if (dn.kind == SK_PARALLEL) {
                for (uint8_t c = 0; c < dn.num_children; ++c) {
                    enter_recursive(dn.children[c], t.history, ev);
                }
            }
        }
    }
}

void StatechartVM::step_event(const Event& ev) {
    // Find enabled transitions: active source, matching event, guard true.
    uint32_t enabled[MAX_TRANS];
    uint32_t ne = 0;
    for (uint32_t i = 0; i < num_trans; ++i) {
        const Transition& t = trans[i];
        if (t.event_id != ev.id) continue;
        if (!active[t.src]) continue;
        if (t.guard_id != 0 && guard_cb != nullptr && !guard_cb(*this, t.guard_id, ev)) continue;
        enabled[ne++] = i;
    }
    if (ne == 0) return;

    // Sort enabled transitions by source depth descending (innermost-first priority!)
    for (uint32_t i = 1; i < ne; ++i) {
        uint32_t key = enabled[i];
        int32_t j = static_cast<int32_t>(i) - 1;
        while (j >= 0 && nodes[trans[enabled[j]].src].depth < nodes[trans[key].src].depth) {
            enabled[j + 1] = enabled[j];
            j--;
        }
        enabled[j + 1] = key;
    }

    // Greedily select non-conflicting transitions (two transitions conflict if their exit regions overlap)
    int16_t selected_lcas[MAX_TRANS];
    uint32_t selected[MAX_TRANS];
    uint32_t ns = 0;
    for (uint32_t i = 0; i < ne; ++i) {
        const Transition& cand = trans[enabled[i]];
        int16_t cand_scope = (cand.kind == TK_INTERNAL) ? cand.src : find_lca(cand.src, cand.dst, cand.kind);
        bool conflict = false;
        for (uint32_t k = 0; k < ns; ++k) {
            const Transition& prev = trans[selected[k]];
            int16_t prev_scope = selected_lcas[k];
            // If cand.src is inside prev_scope or prev.src is inside cand_scope -> conflict
            if (cand.kind != TK_INTERNAL && prev.kind != TK_INTERNAL) {
                if (is_descendant(cand.src, prev_scope) && cand_scope != prev_scope) {
                    // Check if they share any common exit ancestor
                    conflict = true;
                } else if (cand_scope == prev_scope) {
                    conflict = true;
                } else if (is_descendant(prev.src, cand_scope)) {
                    conflict = true;
                }
            } else if (cand.src == prev.src || is_descendant(cand.src, prev_scope) || is_descendant(prev.src, cand_scope)) {
                conflict = true;
            }
            if (conflict) break;
        }
        if (!conflict) {
            selected[ns] = enabled[i];
            selected_lcas[ns] = cand_scope;
            ns++;
        }
    }

    for (uint32_t i = 0; i < ns; ++i) {
        fire_transition(trans[selected[i]], ev);
    }
}

void StatechartVM::process_all(uint32_t max_steps) {
    while (microsteps < max_steps) {
        // First check completion transitions (event_id == -1)
        Event comp_ev{-1, 0};
        uint32_t before = transitions_fired;
        step_event(comp_ev);
        if (transitions_fired > before) {
            microsteps++;
            continue;
        }
        if (eq_count == 0) break;
        Event ev = evq[eq_head];
        eq_head = (eq_head + 1u) % MAX_EVENTS;
        eq_count--;
        microsteps++;
        step_event(ev);
    }
}

bool StatechartVM::check_invariants() const {
    if (num_nodes == 0 || !active[0]) return false;
    for (uint32_t i = 0; i < num_nodes; ++i) {
        const StateNode& n = nodes[i];
        if (!active[i]) {
            for (uint8_t c = 0; c < n.num_children; ++c) {
                if (active[n.children[c]]) return false;
            }
            continue;
        }
        if (n.kind == SK_COMPOSITE && n.num_children > 0) {
            int cnt = 0;
            for (uint8_t c = 0; c < n.num_children; ++c) {
                if (active[n.children[c]]) cnt++;
            }
            if (cnt != 1) return false;
        } else if (n.kind == SK_PARALLEL) {
            for (uint8_t c = 0; c < n.num_children; ++c) {
                if (!active[n.children[c]]) return false;
            }
        }
    }
    return true;
}

uint64_t StatechartVM::hash_state(uint64_t seed) const {
    auto mix = [&](uint64_t v) {
        seed ^= v;
        seed *= 1099511628211ULL;
    };
    mix(trace_hash);
    mix(microsteps);
    mix(transitions_fired);
    for (uint32_t i = 0; i < num_nodes; ++i) {
        mix(active[i] ? 1ULL : 0ULL);
        mix(static_cast<uint64_t>(nodes[i].last_child + 2));
    }
    for (uint32_t i = 0; i < MAX_VARS; ++i) {
        mix(static_cast<uint64_t>(vars[i]));
    }
    return seed;
}

} // namespace harel
