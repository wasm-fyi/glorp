module data_node;

import alex_types;
import linear_model;

struct AlexNodeHeader {
    bool is_leaf;
    short duplication_factor;
    LinearModel model;
    long min_limit;
    long max_limit;
}

enum InsertStatus : int {
    OK = 0,
    UPDATED = 1,
    NEED_EXPAND = 2,
    NEED_SPLIT = 3,
}

struct AlexDataNode {
    AlexNodeHeader hdr;
    long* keys;
    ulong* payloads;
    ulong* bitmap;
    int data_capacity;
    int bitmap_words;
    int num_keys;
    long min_key;
    long max_key;
    ulong local_shifts;
    ulong local_exp_iters;

    bool check_bit(int pos) const {
        return ((bitmap[pos >> 6] >> (pos & 63)) & 1UL) != 0;
    }

    void set_bit(int pos) {
        bitmap[pos >> 6] |= (1UL << (pos & 63));
    }

    void clear_bit(int pos) {
        bitmap[pos >> 6] &= ~(1UL << (pos & 63));
    }

    void init_empty(int cap, long min_lim, long max_lim) {
        hdr.is_leaf = true;
        hdr.duplication_factor = 1;
        hdr.min_limit = min_lim;
        hdr.max_limit = max_lim;
        data_capacity = cap < 16 ? 16 : cap;
        bitmap_words = (data_capacity + 63) >> 6;
        keys = cast(long*)glorp_malloc(cast(size_t)data_capacity * long.sizeof);
        payloads = cast(ulong*)glorp_malloc(cast(size_t)data_capacity * ulong.sizeof);
        bitmap = cast(ulong*)glorp_malloc(cast(size_t)bitmap_words * ulong.sizeof);
        memset(keys, 0, cast(size_t)data_capacity * long.sizeof);
        memset(payloads, 0, cast(size_t)data_capacity * ulong.sizeof);
        memset(bitmap, 0, cast(size_t)bitmap_words * ulong.sizeof);
        num_keys = 0;
        min_key = long.max;
        max_key = long.min;
        local_shifts = 0;
        local_exp_iters = 0;
    }

    void free_storage() {
        if (keys) glorp_free(keys);
        if (payloads) glorp_free(payloads);
        if (bitmap) glorp_free(bitmap);
        keys = null;
        payloads = null;
        bitmap = null;
    }

    int next_occupied(int pos) const {
        int p = pos;
        while (p < data_capacity) {
            int w = p >> 6;
            int b = p & 63;
            ulong mask = bitmap[w] >> b;
            if (mask != 0) {
                while ((mask & 1UL) == 0) {
                    mask >>= 1;
                    p++;
                }
                return p < data_capacity ? p : data_capacity;
            }
            p = (w + 1) << 6;
        }
        return data_capacity;
    }

    int prev_occupied(int pos) const {
        int p = pos;
        while (p >= 0) {
            if (check_bit(p)) return p;
            p--;
        }
        return -1;
    }

    int predict_position(long key) const {
        if (data_capacity <= 1) return 0;
        return hdr.model.predict(key, data_capacity - 1);
    }

    // Exponential search on gapped array returning first occupied/gap position >= key
    int exponential_search_lower_bound(int m, long key) {
        if (num_keys == 0) return m;
        int pos = m;
        if (pos < 0) pos = 0;
        if (pos >= data_capacity) pos = data_capacity - 1;

        int occ = check_bit(pos) ? pos : next_occupied(pos);
        if (occ >= data_capacity) {
            occ = prev_occupied(pos);
            if (occ < 0) return 0;
        }

        if (keys[occ] == key) return occ;

        if (keys[occ] < key) {
            // Search right
            int step = 1;
            int l = occ;
            int r = occ + step;
            while (r < data_capacity) {
                local_exp_iters++;
                int r_occ = next_occupied(r);
                if (r_occ >= data_capacity) {
                    r = data_capacity;
                    break;
                }
                if (keys[r_occ] >= key) {
                    r = r_occ;
                    break;
                }
                l = r_occ;
                step <<= 1;
                r = l + step;
            }
            if (r > data_capacity) r = data_capacity;
            return binary_search_lower_bound(l, r, key);
        } else {
            // Search left
            int step = 1;
            int r = occ;
            int l = occ - step;
            while (l >= 0) {
                local_exp_iters++;
                int l_occ = prev_occupied(l);
                if (l_occ < 0) {
                    l = 0;
                    break;
                }
                if (keys[l_occ] < key) {
                    l = l_occ;
                    break;
                }
                r = l_occ;
                step <<= 1;
                l = r - step;
            }
            if (l < 0) l = 0;
            return binary_search_lower_bound(l, r + 1, key);
        }
    }

    int binary_search_lower_bound(int lo, int hi, long key) const {
        int l = lo;
        int r = hi;
        while (l < r) {
            int mid = l + ((r - l) >> 1);
            int occ = next_occupied(mid);
            if (occ >= r) {
                // No occupied slot in [mid, r)
                r = mid;
            } else if (keys[occ] < key) {
                l = occ + 1;
            } else {
                r = occ;
            }
        }
        return l;
    }

    bool lookup(long key, ref ulong val_out) {
        if (num_keys == 0) return false;
        int pred = predict_position(key);
        int pos = exponential_search_lower_bound(pred, key);
        int occ = next_occupied(pos);
        if (occ < data_capacity && keys[occ] == key) {
            val_out = payloads[occ];
            return true;
        }
        return false;
    }

    int range_scan(long lo_key, long hi_key, ref ulong sum_out) {
        if (num_keys == 0) return 0;
        int pred = predict_position(lo_key);
        int start = exponential_search_lower_bound(pred, lo_key);
        // Also exercise SIMD128 scan on small probe window
        int simd_hit = simd_scan_keys_8(keys, bitmap, start, data_capacity < start + 16 ? data_capacity : start + 16, lo_key);
        int p = (simd_hit >= 0) ? simd_hit : next_occupied(start);
        int cnt = 0;
        while (p < data_capacity) {
            long k = keys[p];
            if (k > hi_key) break;
            if (k >= lo_key) {
                sum_out = (sum_out * 1315423911UL) ^ payloads[p] ^ cast(ulong)k;
                cnt++;
            }
            p = next_occupied(p + 1);
        }
        return cnt;
    }

    void bulk_load_sorted(const long* sorted_keys, const ulong* vals, int n, double density) {
        int cap = cast(int)(cast(double)n / density) + 8;
        if (cap < 16) cap = 16;
        init_empty(cap, hdr.min_limit, hdr.max_limit);

        if (n <= 0) return;
        LinearModelBuilder mb;
        mb.reset();
        for (int i = 0; i < n; i++) {
            double target_pos = (cast(double)i / cast(double)n) * cast(double)(data_capacity - 1);
            mb.add(sorted_keys[i], target_pos);
        }
        hdr.model = mb.build();

        // Model-based placement into gapped array preserving strict sorted order
        int last_pos = -1;
        for (int i = 0; i < n; i++) {
            int pred = hdr.model.predict(sorted_keys[i], data_capacity - 1);
            int pos = pred;
            if (pos <= last_pos) pos = last_pos + 1;
            int remaining = n - i;
            if (pos > data_capacity - remaining) {
                pos = data_capacity - remaining;
            }
            keys[pos] = sorted_keys[i];
            payloads[pos] = vals[i];
            set_bit(pos);
            last_pos = pos;
        }
        num_keys = n;
        min_key = sorted_keys[0];
        max_key = sorted_keys[n - 1];
    }

    int find_closest_gap(int pos) const {
        int left = pos;
        int right = pos;
        while (left >= 0 || right < data_capacity) {
            if (right < data_capacity && !check_bit(right)) return right;
            if (left >= 0 && !check_bit(left)) return left;
            left--;
            right++;
        }
        return -1;
    }

    InsertStatus insert(long key, ulong val) {
        if (num_keys >= cast(int)(cast(double)data_capacity * MAX_DENSITY) || num_keys >= data_capacity - 1) {
            return num_keys >= MAX_NODE_KEYS ? InsertStatus.NEED_SPLIT : InsertStatus.NEED_EXPAND;
        }

        if (num_keys == 0) {
            int pos = data_capacity >> 1;
            keys[pos] = key;
            payloads[pos] = val;
            set_bit(pos);
            num_keys = 1;
            min_key = key;
            max_key = key;
            return InsertStatus.OK;
        }

        int pred = predict_position(key);
        int lb = exponential_search_lower_bound(pred, key);
        int occ = next_occupied(lb);
        if (occ < data_capacity && keys[occ] == key) {
            payloads[occ] = val;
            return InsertStatus.UPDATED;
        }

        // Insert before `occ` (at `lb` if `lb` is a gap, or shift nearest gap)
        int ins_pos = (lb < data_capacity && !check_bit(lb)) ? lb : (occ < data_capacity ? occ : data_capacity - 1);

        if (check_bit(ins_pos)) {
            int gap = find_closest_gap(ins_pos);
            if (gap < 0) {
                return num_keys >= MAX_NODE_KEYS ? InsertStatus.NEED_SPLIT : InsertStatus.NEED_EXPAND;
            }
            if (gap > ins_pos) {
                // Shift [ins_pos .. gap-1] right by 1 -> gap is now occupied, ins_pos becomes free
                // Note: keys[ins_pos] >= key, so putting key at ins_pos preserves sorted order
                for (int j = gap; j > ins_pos; j--) {
                    keys[j] = keys[j - 1];
                    payloads[j] = payloads[j - 1];
                    if (check_bit(j - 1)) set_bit(j); else clear_bit(j);
                    local_shifts++;
                }
            } else {
                // gap < ins_pos: shift [gap+1 .. ins_pos] left by 1, wait:
                // occupied items <= ins_pos-1 are < key; if ins_pos is occupied with keys[ins_pos] > key,
                // shift [gap+1 .. ins_pos-1] left by 1 so ins_pos - 1 becomes free!
                int shift_end = (keys[ins_pos] > key) ? (ins_pos - 1) : ins_pos;
                if (shift_end < gap) shift_end = gap;
                for (int j = gap; j < shift_end; j++) {
                    keys[j] = keys[j + 1];
                    payloads[j] = payloads[j + 1];
                    if (check_bit(j + 1)) set_bit(j); else clear_bit(j);
                    local_shifts++;
                }
                ins_pos = shift_end;
            }
        } else {
            // ins_pos is a gap, check order vs left/right occupied neighbors
            int prev_o = prev_occupied(ins_pos - 1);
            if (prev_o >= 0 && keys[prev_o] > key) {
                // Shouldn't happen from lower_bound unless lb shifted; keep safe fallback
                return InsertStatus.NEED_EXPAND;
            }
        }

        keys[ins_pos] = key;
        payloads[ins_pos] = val;
        set_bit(ins_pos);
        num_keys++;
        if (key < min_key) min_key = key;
        if (key > max_key) max_key = key;

        // If average shifts gets excessive, trigger expansion/retrain
        if (local_shifts > cast(ulong)data_capacity * 3 && num_keys > 64) {
            return num_keys >= MAX_NODE_KEYS ? InsertStatus.NEED_SPLIT : InsertStatus.NEED_EXPAND;
        }
        return InsertStatus.OK;
    }

    int extract_sorted(long* out_k, ulong* out_v) const {
        int cnt = 0;
        int p = next_occupied(0);
        while (p < data_capacity) {
            out_k[cnt] = keys[p];
            out_v[cnt] = payloads[p];
            cnt++;
            p = next_occupied(p + 1);
        }
        return cnt;
    }

    void expand_and_retrain(double target_density) {
        if (num_keys <= 0) return;
        long* tmp_k = cast(long*)glorp_malloc(cast(size_t)num_keys * long.sizeof);
        ulong* tmp_v = cast(ulong*)glorp_malloc(cast(size_t)num_keys * ulong.sizeof);
        int n = extract_sorted(tmp_k, tmp_v);
        short saved_dup = hdr.duplication_factor;
        long min_l = hdr.min_limit;
        long max_l = hdr.max_limit;
        free_storage();
        hdr.min_limit = min_l;
        hdr.max_limit = max_l;
        bulk_load_sorted(tmp_k, tmp_v, n, target_density);
        hdr.duplication_factor = saved_dup;
        glorp_free(tmp_k);
        glorp_free(tmp_v);
    }

    bool verify_sorted(ref int count_out, ref ulong hash_out) const {
        long prev = long.min;
        bool first = true;
        int cnt = 0;
        int p = next_occupied(0);
        while (p < data_capacity) {
            long k = keys[p];
            if (!first && k <= prev) return false;
            prev = k;
            first = false;
            cnt++;
            hash_out = (hash_out * 1099511628211UL) ^ cast(ulong)k ^ payloads[p];
            p = next_occupied(p + 1);
        }
        count_out = cnt;
        hash_out ^= alex_bitmap_digest(bitmap, bitmap_words);
        return cnt == num_keys;
    }
}
