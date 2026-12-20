module dat;

import core.volatile : volatileStore;

extern(C) @nogc nothrow:

void* memset(void* dst, int c, size_t n) {
    ubyte* p = cast(ubyte*)dst;
    ubyte b = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) {
        volatileStore(p + i, b);
    }
    return dst;
}

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        volatileStore(d + i, s[i]);
    }
    return dst;
}

enum int MAX_STATES = 65_536;
enum int TERM_CODE  = 1;
enum int MIN_CODE   = 1;
enum int MAX_CODE   = 257; // 1 for TERM_CODE, 2..257 for ubyte 0..255

struct DoubleArrayTrie {
    int[MAX_STATES] base_arr;
    int[MAX_STATES] check_arr;
    int max_used;
    int first_free;
    uint num_keys;
    uint num_relocations;
}

void dat_init(DoubleArrayTrie* dat) {
    for (int i = 0; i < MAX_STATES; i++) {
        dat.base_arr[i] = 0;
        dat.check_arr[i] = 0;
    }
    // State 0 is reserved as unused sentinel; state 1 is root.
    dat.base_arr[1] = 1;
    dat.check_arr[1] = -1;
    dat.max_used = 1;
    dat.first_free = 2;
    dat.num_keys = 0;
    dat.num_relocations = 0;
}

private void advance_first_free(DoubleArrayTrie* dat) {
    while (dat.first_free < MAX_STATES && dat.check_arr[dat.first_free] != 0) {
        dat.first_free++;
    }
}

private int xcheck(DoubleArrayTrie* dat, const(int)* codes, int count) {
    if (count <= 0) return 1;
    advance_first_free(dat);
    int start_pos = dat.first_free;
    if (start_pos < codes[0] + 1) start_pos = codes[0] + 1;

    for (int pos = start_pos; pos < MAX_STATES; pos++) {
        int cand_base = pos - codes[0];
        if (cand_base < 1) continue;
        if (cand_base + codes[count - 1] >= MAX_STATES) return -1;

        bool ok = true;
        for (int i = 0; i < count; i++) {
            if (dat.check_arr[cand_base + codes[i]] != 0) {
                ok = false;
                break;
            }
        }
        if (ok) return cand_base;
    }
    return -1;
}

private int collect_children(const DoubleArrayTrie* dat, int state, int* out_codes) {
    int b = dat.base_arr[state];
    if (b <= 0) return 0;
    int cnt = 0;
    int limit = MAX_CODE;
    if (b + limit >= MAX_STATES) limit = MAX_STATES - 1 - b;
    for (int c = MIN_CODE; c <= limit; c++) {
        if (dat.check_arr[b + c] == state) {
            out_codes[cnt++] = c;
        }
    }
    return cnt;
}

// Relocate `state` to a new base that fits all its existing children plus `extra_code` (if > 0).
private bool relocate_state(DoubleArrayTrie* dat, int state, int extra_code) {
    int[260] codes;
    int cnt = collect_children(dat, state, codes.ptr);

    int[260] test_codes;
    int test_cnt = 0;
    bool extra_added = (extra_code <= 0);
    for (int i = 0; i < cnt; i++) {
        if (!extra_added && extra_code < codes[i]) {
            test_codes[test_cnt++] = extra_code;
            extra_added = true;
        }
        test_codes[test_cnt++] = codes[i];
    }
    if (!extra_added) {
        test_codes[test_cnt++] = extra_code;
    }

    int old_base = dat.base_arr[state];
    int new_base = xcheck(dat, test_codes.ptr, test_cnt);
    if (new_base < 0) return false;

    for (int i = 0; i < cnt; i++) {
        int c = codes[i];
        int old_child = old_base + c;
        int new_child = new_base + c;
        int child_base = dat.base_arr[old_child];

        dat.base_arr[new_child] = child_base;
        dat.check_arr[new_child] = state;
        if (new_child > dat.max_used) dat.max_used = new_child;

        // Reparent grandchildren if child is not a leaf
        if (child_base > 0) {
            int limit = MAX_CODE;
            if (child_base + limit >= MAX_STATES) limit = MAX_STATES - 1 - child_base;
            for (int gc = MIN_CODE; gc <= limit; gc++) {
                if (dat.check_arr[child_base + gc] == old_child) {
                    dat.check_arr[child_base + gc] = new_child;
                }
            }
        }

        dat.base_arr[old_child] = 0;
        dat.check_arr[old_child] = 0;
        if (old_child < dat.first_free) dat.first_free = old_child;
    }

    dat.base_arr[state] = new_base;
    dat.num_relocations++;
    return true;
}

bool dat_insert(DoubleArrayTrie* dat, const(ubyte)* key, uint len, int value) {
    if (value < 0) return false;
    int state = 1;

    for (uint i = 0; i <= len; i++) {
        int code = (i < len) ? (cast(int)key[i] + 2) : TERM_CODE;
        int b = dat.base_arr[state];
        if (b <= 0) return false;

        int next = b + code;
        if (next >= MAX_STATES || dat.check_arr[next] != state) {
            // Need to allocate transition `state --(code)--> next`
            if (next >= MAX_STATES || dat.check_arr[next] != 0) {
                // Collision: choose smaller child set between `state` and `conflict_owner`
                int[260] s_children;
                int s_cnt = collect_children(dat, state, s_children.ptr);
                bool move_self = true;
                int conflict_owner = (next < MAX_STATES) ? dat.check_arr[next] : -1;
                if (conflict_owner > 1) {
                    int[260] o_children;
                    int o_cnt = collect_children(dat, conflict_owner, o_children.ptr);
                    if (o_cnt < s_cnt + 1) {
                        move_self = false;
                    }
                }
                if (move_self) {
                    if (!relocate_state(dat, state, code)) return false;
                } else {
                    if (!relocate_state(dat, conflict_owner, 0)) {
                        if (!relocate_state(dat, state, code)) return false;
                    }
                }
                b = dat.base_arr[state];
                next = b + code;
                if (next >= MAX_STATES || dat.check_arr[next] != 0) return false;
            }

            dat.check_arr[next] = state;
            if (next > dat.max_used) dat.max_used = next;

            if (code == TERM_CODE) {
                dat.base_arr[next] = -(value + 1);
                dat.num_keys++;
                return true;
            } else {
                // Pick a valid initial base for the newly created internal node
                int next_code = (i + 1 < len) ? (cast(int)key[i + 1] + 2) : TERM_CODE;
                int[1] one = [next_code];
                int nb = xcheck(dat, one.ptr, 1);
                if (nb < 0) return false;
                dat.base_arr[next] = nb;
            }
        } else if (code == TERM_CODE) {
            // Update existing key value
            dat.base_arr[next] = -(value + 1);
            return true;
        }
        state = next;
    }
    return false;
}

// Fast sorted bulk builder (Aoe / Darts style) over sorted keys
struct KeySlice {
    const(ubyte)* ptr;
    uint len;
    int val;
}

private bool build_range(DoubleArrayTrie* dat, int state, const(KeySlice)* keys, uint lo, uint hi, uint depth) {
    int[260] codes;
    uint[261] split_lo;
    uint[261] split_hi;
    int cnt = 0;

    uint idx = lo;
    if (keys[idx].len == depth) {
        codes[cnt] = TERM_CODE;
        split_lo[cnt] = idx;
        split_hi[cnt] = idx + 1;
        cnt++;
        idx++;
        // Skip duplicate keys at same depth if any
        while (idx < hi && keys[idx].len == depth) idx++;
    }

    while (idx < hi) {
        ubyte ch = keys[idx].ptr[depth];
        uint start = idx;
        while (idx < hi && keys[idx].ptr[depth] == ch) idx++;
        codes[cnt] = cast(int)ch + 2;
        split_lo[cnt] = start;
        split_hi[cnt] = idx;
        cnt++;
    }

    if (cnt == 0) return true;

    int b = xcheck(dat, codes.ptr, cnt);
    if (b < 0) return false;
    dat.base_arr[state] = b;

    for (int i = 0; i < cnt; i++) {
        int next = b + codes[i];
        dat.check_arr[next] = state;
        if (next > dat.max_used) dat.max_used = next;
        if (codes[i] == TERM_CODE) {
            dat.base_arr[next] = -(keys[split_lo[i]].val + 1);
            dat.num_keys++;
        }
    }

    for (int i = 0; i < cnt; i++) {
        if (codes[i] != TERM_CODE) {
            int next = b + codes[i];
            if (!build_range(dat, next, keys, split_lo[i], split_hi[i], depth + 1)) {
                return false;
            }
        }
    }
    return true;
}

bool dat_build_sorted(DoubleArrayTrie* dat, const(KeySlice)* keys, uint count) {
    dat_init(dat);
    if (count == 0) return true;
    return build_range(dat, 1, keys, 0, count, 0);
}

int dat_lookup(const DoubleArrayTrie* dat, const(ubyte)* key, uint len) {
    int state = 1;
    for (uint i = 0; i < len; i++) {
        int b = dat.base_arr[state];
        if (b <= 0) return -1;
        int next = b + cast(int)key[i] + 2;
        if (next >= MAX_STATES || dat.check_arr[next] != state) return -1;
        state = next;
    }
    int b = dat.base_arr[state];
    if (b <= 0) return -1;
    int term = b + TERM_CODE;
    if (term >= MAX_STATES || dat.check_arr[term] != state) return -1;
    int v = dat.base_arr[term];
    return (v < 0) ? (-v - 1) : -1;
}

uint dat_common_prefix_search(
    const DoubleArrayTrie* dat,
    const(ubyte)* text,
    uint len,
    int* out_vals,
    uint* out_lens,
    uint max_out
) {
    uint found = 0;
    int state = 1;
    for (uint i = 0; i < len; i++) {
        int b = dat.base_arr[state];
        if (b <= 0) break;
        int next = b + cast(int)text[i] + 2;
        if (next >= MAX_STATES || dat.check_arr[next] != state) break;
        state = next;

        int nb = dat.base_arr[state];
        if (nb > 0) {
            int term = nb + TERM_CODE;
            if (term < MAX_STATES && dat.check_arr[term] == state && dat.base_arr[term] < 0) {
                if (found < max_out) {
                    out_vals[found] = -dat.base_arr[term] - 1;
                    out_lens[found] = i + 1;
                }
                found++;
            }
        }
    }
    return found;
}
