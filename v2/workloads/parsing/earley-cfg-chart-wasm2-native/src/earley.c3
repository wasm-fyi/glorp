module earley;

struct ParseOutcome {
    bool accepted;
    ulong parse_count;
    ulong tree_hash;
    uint total_items;
    uint total_packed;
}

fn void advance_over_completed(Grammar* g, Chart* c, int wait_idx, int comp_idx, ushort pos) {
    EarleyItem* w = &c.items[wait_idx];
    bool is_new = false;
    int adv = chart_get_or_add(c, pos, w.rule, (ushort)(w.dot + 1), w.origin, &is_new);
    if (adv >= 0) {
        chart_add_bp(c, adv, wait_idx, comp_idx);
    }
}

fn ulong count_trees_rec(Chart* c, int item_idx) {
    if (item_idx < 0) return 1;
    if (c.memo_seen[item_idx] == 2) return (ulong)c.memo_cnt[item_idx];
    if (c.memo_seen[item_idx] == 1) return 0; // cycle break for cyclic grammars

    c.memo_seen[item_idx] = 1;
    EarleyItem* it = &c.items[item_idx];
    ulong total = 0;

    if (it.dot == 0) {
        total = 1;
    } else {
        int bp = it.first_bp;
        while (bp >= 0) {
            PackedLink* pl = &c.packed[bp];
            ulong left_c = count_trees_rec(c, pl.prev_item);
            ulong right_c = (pl.comp_item >= 0) ? count_trees_rec(c, pl.comp_item) : 1UL;
            total += left_c * right_c;
            bp = pl.next_bp;
        }
    }

    c.memo_cnt[item_idx] = (long)total;
    c.memo_seen[item_idx] = 2;
    return total;
}

fn ulong hash_leftmost_tree(Grammar* g, Chart* c, int item_idx, ulong h_in, uint depth) {
    if (item_idx < 0 || depth > 96) return h_in;
    EarleyItem* it = &c.items[item_idx];
    ulong h = h_in ^ (((ulong)it.rule << 32) | ((ulong)it.dot << 16) | (ulong)it.origin);
    h = (h * 1099511628211UL) ^ (h >> 31);

    if (it.dot == 0) return h;
    // Choose the last-inserted or smallest packed link deterministically (first_bp is deterministic)
    int bp = it.first_bp;
    if (bp >= 0) {
        PackedLink* pl = &c.packed[bp];
        h = hash_leftmost_tree(g, c, pl.prev_item, h, depth + 1);
        if (pl.comp_item >= 0) {
            h = hash_leftmost_tree(g, c, pl.comp_item, h, depth + 1);
        }
    }
    return h;
}

fn ParseOutcome earley_parse(Grammar* g, Chart* c, uint[] tokens) {
    uint n = (uint)tokens.len;
    ParseOutcome out = { .accepted = false, .parse_count = 0, .tree_hash = 0, .total_items = 0, .total_packed = 0 };
    if (n + 1 >= MAX_POS) return out;

    chart_reset(c, n);

    // Seed S[0] with all productions for g.start_sym
    uint start_idx = g.start_sym - NT_BASE;
    uint off = g.rules_by_nt_off[start_idx];
    uint cnt = g.rules_by_nt_cnt[start_idx];
    for (uint i = 0; i < cnt; i++) {
        uint rid = g.sorted_rule_ids[off + i];
        bool dummy = false;
        chart_get_or_add(c, 0, (ushort)rid, 0, 0, &dummy);
    }

    for (ushort pos = 0; pos <= (ushort)n; pos++) {
        // Track completed items originating at `pos` (nullables) so late-predicted items advance immediately
        int[128] null_comps;
        uint null_comp_cnt = 0;

        int cur = c.set_head[pos];
        while (cur >= 0) {
            EarleyItem it = c.items[cur];
            Rule* rule = &g.rules[it.rule];

            if ((uint)it.dot < rule.rhs_len) {
                uint next_sym = rule.rhs[it.dot];
                if (is_nonterm(next_sym)) {
                    // PREDICT
                    uint nt_i = next_sym - NT_BASE;
                    uint p_off = g.rules_by_nt_off[nt_i];
                    uint p_cnt = g.rules_by_nt_cnt[nt_i];
                    for (uint k = 0; k < p_cnt; k++) {
                        uint rid = g.sorted_rule_ids[p_off + k];
                        bool is_new = false;
                        chart_get_or_add(c, pos, (ushort)rid, 0, pos, &is_new);
                    }
                    // If next_sym already completed over empty span [pos..pos], advance immediately
                    for (uint nc = 0; nc < null_comp_cnt; nc++) {
                        int comp_idx = null_comps[nc];
                        uint comp_lhs = g.rules[c.items[comp_idx].rule].lhs;
                        if (comp_lhs == next_sym) {
                            advance_over_completed(g, c, cur, comp_idx, pos);
                        }
                    }
                } else {
                    // SCAN
                    if ((uint)pos < n && tokens[pos] == next_sym) {
                        bool is_new = false;
                        int nxt = chart_get_or_add(c, (ushort)(pos + 1), it.rule, (ushort)(it.dot + 1), it.origin, &is_new);
                        if (nxt >= 0) {
                            chart_add_bp(c, nxt, cur, -1);
                        }
                    }
                }
            } else {
                // COMPLETE: (B -> gamma ., orig)
                uint lhs = rule.lhs;
                if (it.origin == pos && null_comp_cnt < 128) {
                    null_comps[null_comp_cnt++] = cur;
                }
                int w_idx = c.set_head[it.origin];
                while (w_idx >= 0) {
                    EarleyItem* w = &c.items[w_idx];
                    Rule* wr = &g.rules[w.rule];
                    if ((uint)w.dot < wr.rhs_len && wr.rhs[w.dot] == lhs) {
                        advance_over_completed(g, c, w_idx, cur, pos);
                    }
                    w_idx = w.next_in_set;
                }
            }

            cur = c.items[cur].next_in_set;
        }
    }

    // Check acceptance in S[n]: any completed start_sym item with origin == 0
    for (uint i = 0; i < c.item_cnt; i++) {
        c.memo_seen[i] = 0;
        c.memo_cnt[i] = 0;
    }

    int cur = c.set_head[n];
    ulong total_trees = 0;
    ulong th = 14695981039346656037UL;
    while (cur >= 0) {
        EarleyItem* it = &c.items[cur];
        Rule* rule = &g.rules[it.rule];
        if (rule.lhs == g.start_sym && (uint)it.dot == rule.rhs_len && it.origin == 0) {
            out.accepted = true;
            total_trees += count_trees_rec(c, cur);
            th = hash_leftmost_tree(g, c, cur, th, 0);
        }
        cur = it.next_in_set;
    }

    out.parse_count = total_trees;
    out.tree_hash = th;
    out.total_items = c.item_cnt;
    out.total_packed = c.packed_cnt;
    return out;
}
