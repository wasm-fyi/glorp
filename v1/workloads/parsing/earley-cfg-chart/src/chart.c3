module earley;

const usz MAX_POS = 64;
const usz MAX_ITEMS = 8192;
const usz MAX_PACKED = 16384;
const usz HASH_CAP = 16384; // power of 2

struct EarleyItem {
    ushort rule;
    ushort dot;
    ushort origin;
    ushort pos;
    int first_bp; // linked list head into packed_nodes (-1 if none)
    int next_in_set; // linked list of items in S[pos]
}

struct PackedLink {
    int prev_item; // -1 for dot==0 or scan-from-dot-0? Actually prev_item is item with dot-1 at pos (scan) or mid (complete)
    int comp_item; // >=0 if completed nonterminal item, -1 if scanned terminal or start
    int next_bp;   // next alternative derivation for same EarleyItem
}

struct Chart {
    EarleyItem[MAX_ITEMS] items;
    uint item_cnt;

    PackedLink[MAX_PACKED] packed;
    uint packed_cnt;

    int[MAX_POS] set_head;
    int[MAX_POS] set_tail;
    uint[MAX_POS] set_size;

    // Open-addressing hash map: (pos, rule, dot, origin) -> item_idx + 1 (0 = empty)
    int[HASH_CAP] ht_item_plus1;

    // Memoized tree counts per item (0 = uncomputed, -1 = visiting/cycle)
    long[MAX_ITEMS] memo_cnt;
    uint[MAX_ITEMS] memo_seen;
}

fn uint hash_key(ushort pos, ushort rule, ushort dot, ushort origin) @inline {
    uint h = (uint)pos * 2654435761u;
    h ^= (uint)rule * 2246822519u;
    h ^= (uint)dot * 3266489917u;
    h ^= (uint)origin * 668265263u;
    h ^= h >> 16;
    return h & (uint)(HASH_CAP - 1);
}

fn void chart_reset(Chart* c, uint n_tokens) {
    c.item_cnt = 0;
    c.packed_cnt = 0;
    for (uint i = 0; i <= n_tokens && i < MAX_POS; i++) {
        c.set_head[i] = -1;
        c.set_tail[i] = -1;
        c.set_size[i] = 0;
    }
    for (usz i = 0; i < HASH_CAP; i++) {
        c.ht_item_plus1[i] = 0;
    }
}

fn int chart_find_item(Chart* c, ushort pos, ushort rule, ushort dot, ushort origin) {
    uint idx = hash_key(pos, rule, dot, origin);
    for (uint step = 0; step < HASH_CAP; step++) {
        int val = c.ht_item_plus1[idx];
        if (val == 0) return -1;
        int ii = val - 1;
        EarleyItem* it = &c.items[ii];
        if (it.pos == pos && it.rule == rule && it.dot == dot && it.origin == origin) {
            return ii;
        }
        idx = (idx + 1) & (uint)(HASH_CAP - 1);
    }
    return -1;
}

// Returns item index and whether it was newly inserted
fn int chart_get_or_add(Chart* c, ushort pos, ushort rule, ushort dot, ushort origin, bool* is_new) {
    uint idx = hash_key(pos, rule, dot, origin);
    for (uint step = 0; step < HASH_CAP; step++) {
        int val = c.ht_item_plus1[idx];
        if (val == 0) {
            if (c.item_cnt >= MAX_ITEMS || pos >= MAX_POS) {
                *is_new = false;
                return -1;
            }
            int ii = (int)c.item_cnt++;
            c.items[ii] = {
                .rule = rule,
                .dot = dot,
                .origin = origin,
                .pos = pos,
                .first_bp = -1,
                .next_in_set = -1,
            };
            if (c.set_head[pos] < 0) {
                c.set_head[pos] = ii;
                c.set_tail[pos] = ii;
            } else {
                c.items[c.set_tail[pos]].next_in_set = ii;
                c.set_tail[pos] = ii;
            }
            c.set_size[pos]++;
            c.ht_item_plus1[idx] = ii + 1;
            *is_new = true;
            return ii;
        }
        int ii = val - 1;
        EarleyItem* it = &c.items[ii];
        if (it.pos == pos && it.rule == rule && it.dot == dot && it.origin == origin) {
            *is_new = false;
            return ii;
        }
        idx = (idx + 1) & (uint)(HASH_CAP - 1);
    }
    *is_new = false;
    return -1;
}

fn void chart_add_bp(Chart* c, int item_idx, int prev_item, int comp_item) {
    if (item_idx < 0) return;
    // Deduplicate identical packed derivation link
    int cur = c.items[item_idx].first_bp;
    while (cur >= 0) {
        if (c.packed[cur].prev_item == prev_item && c.packed[cur].comp_item == comp_item) {
            return;
        }
        cur = c.packed[cur].next_bp;
    }
    if (c.packed_cnt >= MAX_PACKED) return;
    int pid = (int)c.packed_cnt++;
    c.packed[pid] = {
        .prev_item = prev_item,
        .comp_item = comp_item,
        .next_bp = c.items[item_idx].first_bp,
    };
    c.items[item_idx].first_bp = pid;
}
