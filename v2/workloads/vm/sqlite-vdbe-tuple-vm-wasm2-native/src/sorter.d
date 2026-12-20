module sorter;

import types;

extern(C) @nogc nothrow:

enum uint SORTER_MAX_ROWS = 2048;
enum uint SORTER_MAX_KEYS = 8;

struct Sorter {
    bool is_open;
    uint num_keys;
    bool[SORTER_MAX_KEYS] desc;
    RecRef[SORTER_MAX_ROWS] rows;
    RecRef[SORTER_MAX_ROWS] scratch;
    uint count;
    uint cursor_pos;
    bool sorted;
}

void sorter_open(Sorter* s, uint num_keys, uint desc_mask) {
    s.is_open = true;
    s.num_keys = num_keys > SORTER_MAX_KEYS ? SORTER_MAX_KEYS : num_keys;
    for (uint i = 0; i < SORTER_MAX_KEYS; i++) {
        s.desc[i] = ((desc_mask >> i) & 1) != 0;
    }
    s.count = 0;
    s.cursor_pos = 0;
    s.sorted = false;
}

bool sorter_insert(Sorter* s, RecRef rec) {
    if (!s.is_open || s.count >= SORTER_MAX_ROWS) return false;
    s.rows[s.count++] = rec;
    return true;
}

private int cmp_sorter_rows(const(Sorter)* s, RecRef a, RecRef b) {
    for (uint k = 0; k < s.num_keys; k++) {
        Mem ma = decode_record_col(a, k);
        Mem mb = decode_record_col(b, k);
        int c = mem_cmp(&ma, &mb);
        if (c != 0) {
            return s.desc[k] ? -c : c;
        }
    }
    return 0;
}

// Bottom-up iterative merge sort
bool sorter_sort(Sorter* s) {
    if (!s.is_open) return false;
    uint n = s.count;
    for (uint width = 1; width < n; width *= 2) {
        for (uint i = 0; i < n; i += 2 * width) {
            uint mid = i + width;
            if (mid > n) mid = n;
            uint right = i + 2 * width;
            if (right > n) right = n;

            uint l = i;
            uint r = mid;
            uint dst = i;
            while (l < mid && r < right) {
                if (cmp_sorter_rows(s, s.rows[l], s.rows[r]) <= 0) {
                    s.scratch[dst++] = s.rows[l++];
                } else {
                    s.scratch[dst++] = s.rows[r++];
                }
            }
            while (l < mid) s.scratch[dst++] = s.rows[l++];
            while (r < right) s.scratch[dst++] = s.rows[r++];
        }
        for (uint k = 0; k < n; k++) {
            s.rows[k] = s.scratch[k];
        }
    }
    s.sorted = true;
    s.cursor_pos = 0;
    return n > 0;
}

bool sorter_next(Sorter* s) {
    if (!s.is_open || !s.sorted) return false;
    if (s.cursor_pos + 1 >= s.count) return false;
    s.cursor_pos++;
    return true;
}

Mem sorter_column(const(Sorter)* s, uint col_idx) {
    if (!s.is_open || !s.sorted || s.cursor_pos >= s.count) return mem_null();
    return decode_record_col(s.rows[s.cursor_pos], col_idx);
}

RecRef sorter_current(const(Sorter)* s) {
    RecRef empty;
    empty.off = 0;
    empty.len = 0;
    if (!s.is_open || !s.sorted || s.cursor_pos >= s.count) return empty;
    return s.rows[s.cursor_pos];
}
