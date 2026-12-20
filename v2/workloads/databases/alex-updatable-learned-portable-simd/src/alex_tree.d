module alex_tree;

import alex_types;
import linear_model;
import data_node;
import model_node;

struct AlexIndex {
    AlexNodeHeader* root;
    AlexStats stats;

    void init_index() {
        root = null;
        memset(&stats, 0, AlexStats.sizeof);
    }

    void bulk_load(const long* keys, const ulong* vals, int n) {
        if (n <= MAX_NODE_KEYS / 2) {
            AlexDataNode* leaf = cast(AlexDataNode*)glorp_malloc(AlexDataNode.sizeof);
            leaf.bulk_load_sorted(keys, vals, n, INIT_DENSITY);
            root = &leaf.hdr;
            return;
        }

        // Partition initial dataset into multiple data nodes under a root model node
        int fanout = 16;
        while (fanout < MAX_FANOUT && (n / fanout) > (MAX_NODE_KEYS / 3)) {
            fanout <<= 1;
        }
        AlexModelNode* mroot = cast(AlexModelNode*)glorp_malloc(AlexModelNode.sizeof);
        mroot.init_model(fanout, keys[0], keys[n - 1]);

        LinearModelBuilder mb;
        mb.reset();
        for (int i = 0; i < n; i++) {
            double slot = (cast(double)i / cast(double)n) * cast(double)(fanout - 1);
            mb.add(keys[i], slot);
        }
        mroot.hdr.model = mb.build();

        // Assign contiguous key ranges per model slot (merge empty slots with neighbor)
        int cur_start = 0;
        for (int s = 0; s < fanout; ) {
            int end = cur_start;
            while (end < n && mroot.hdr.model.predict(keys[end], fanout - 1) <= s) {
                end++;
            }
            if (end == cur_start) {
                // Find next non-empty slot to share
                int next_s = s + 1;
                while (next_s < fanout && (end == cur_start)) {
                    while (end < n && mroot.hdr.model.predict(keys[end], fanout - 1) <= next_s) {
                        end++;
                    }
                    if (end == cur_start) next_s++;
                }
                if (end == cur_start) end = n;
                int span = (next_s < fanout) ? (next_s - s + 1) : (fanout - s);
                // Ensure span is power of 2 or assign each slot safely
                AlexDataNode* leaf = cast(AlexDataNode*)glorp_malloc(AlexDataNode.sizeof);
                leaf.bulk_load_sorted(keys + cur_start, vals + cur_start, end - cur_start, INIT_DENSITY);
                leaf.hdr.duplication_factor = cast(short)span;
                for (int k = 0; k < span && s + k < fanout; k++) {
                    mroot.children[s + k] = &leaf.hdr;
                }
                cur_start = end;
                s += span;
            } else {
                AlexDataNode* leaf = cast(AlexDataNode*)glorp_malloc(AlexDataNode.sizeof);
                leaf.bulk_load_sorted(keys + cur_start, vals + cur_start, end - cur_start, INIT_DENSITY);
                leaf.hdr.duplication_factor = 1;
                mroot.children[s] = &leaf.hdr;
                cur_start = end;
                s++;
            }
        }
        // Any remaining keys go to last leaf
        if (cur_start < n) {
            AlexDataNode* last_leaf = cast(AlexDataNode*)mroot.children[fanout - 1];
            int old_n = last_leaf.num_keys;
            int rem = n - cur_start;
            long* tk = cast(long*)glorp_malloc(cast(size_t)(old_n + rem) * long.sizeof);
            ulong* tv = cast(ulong*)glorp_malloc(cast(size_t)(old_n + rem) * ulong.sizeof);
            int got = last_leaf.extract_sorted(tk, tv);
            memcpy(tk + got, keys + cur_start, cast(size_t)rem * long.sizeof);
            memcpy(tv + got, vals + cur_start, cast(size_t)rem * ulong.sizeof);
            last_leaf.free_storage();
            last_leaf.bulk_load_sorted(tk, tv, got + rem, INIT_DENSITY);
            glorp_free(tk);
            glorp_free(tv);
        }
        root = &mroot.hdr;
    }

    AlexDataNode* find_leaf(long key, AlexModelNode** path_nodes, int* path_slots, ref int depth_out) {
        AlexNodeHeader* cur = root;
        int d = 0;
        while (cur && !cur.is_leaf && d < MAX_TREE_DEPTH) {
            AlexModelNode* mn = cast(AlexModelNode*)cur;
            int slot = mn.predict_child_idx(key);
            path_nodes[d] = mn;
            path_slots[d] = slot;
            d++;
            cur = mn.children[slot];
        }
        depth_out = d;
        return cast(AlexDataNode*)cur;
    }

    bool lookup(long key, ref ulong val_out) {
        stats.num_lookups++;
        AlexModelNode*[MAX_TREE_DEPTH] path;
        int[MAX_TREE_DEPTH] slots;
        int depth = 0;
        AlexDataNode* leaf = find_leaf(key, path.ptr, slots.ptr, depth);
        if (!leaf) return false;
        ulong before_iters = leaf.local_exp_iters;
        bool found = leaf.lookup(key, val_out);
        stats.total_exp_iters += (leaf.local_exp_iters - before_iters);
        return found;
    }

    int range_scan(long lo_key, long hi_key, ref ulong sum_out) {
        stats.num_range_scans++;
        // Collect unique leaves in key order and scan those overlapping [lo_key, hi_key]
        int total = 0;
        scan_node(root, lo_key, hi_key, sum_out, total);
        return total;
    }

    void scan_node(AlexNodeHeader* node, long lo_key, long hi_key, ref ulong sum_out, ref int total) {
        if (!node) return;
        if (node.is_leaf) {
            AlexDataNode* leaf = cast(AlexDataNode*)node;
            if (leaf.num_keys > 0 && leaf.max_key >= lo_key && leaf.min_key <= hi_key) {
                total += leaf.range_scan(lo_key, hi_key, sum_out);
            }
            return;
        }
        AlexModelNode* mn = cast(AlexModelNode*)node;
        int start_slot = mn.predict_child_idx(lo_key);
        int end_slot = mn.predict_child_idx(hi_key);
        AlexNodeHeader* prev = null;
        for (int s = start_slot; s <= end_slot; s++) {
            AlexNodeHeader* ch = mn.children[s];
            if (ch != prev) {
                scan_node(ch, lo_key, hi_key, sum_out, total);
                prev = ch;
            }
        }
    }

    void split_data_node(AlexDataNode* leaf, AlexModelNode** path, int* slots, int depth) {
        int n = leaf.num_keys;
        if (n < 4) {
            leaf.expand_and_retrain(INIT_DENSITY);
            stats.num_expansions++;
            return;
        }

        long* tmp_k = cast(long*)glorp_malloc(cast(size_t)n * long.sizeof);
        ulong* tmp_v = cast(ulong*)glorp_malloc(cast(size_t)n * ulong.sizeof);
        int cnt = leaf.extract_sorted(tmp_k, tmp_v);
        int mid = cnt >> 1;

        AlexDataNode* left = cast(AlexDataNode*)glorp_malloc(AlexDataNode.sizeof);
        AlexDataNode* right = cast(AlexDataNode*)glorp_malloc(AlexDataNode.sizeof);
        left.bulk_load_sorted(tmp_k, tmp_v, mid, INIT_DENSITY);
        right.bulk_load_sorted(tmp_k + mid, tmp_v + mid, cnt - mid, INIT_DENSITY);
        glorp_free(tmp_k);
        glorp_free(tmp_v);

        if (depth == 0) {
            // Root itself was a data node -> create new root AlexModelNode with 2 children
            AlexModelNode* new_root = cast(AlexModelNode*)glorp_malloc(AlexModelNode.sizeof);
            new_root.init_model(2, left.min_key, right.max_key);
            new_root.hdr.model.pivot = left.max_key;
            new_root.hdr.model.a = 1.0;
            new_root.hdr.model.b = 0.0;
            new_root.children[0] = &left.hdr;
            new_root.children[1] = &right.hdr;
            root = &new_root.hdr;
            leaf.free_storage();
            glorp_free(leaf);
            stats.num_downwards_splits++;
            return;
        }

        AlexModelNode* parent = path[depth - 1];
        int first_slot = 0;
        int span = 0;
        if (!parent.find_child_span(&leaf.hdr, first_slot, span)) {
            // Fallback: expand
            left.free_storage(); glorp_free(left);
            right.free_storage(); glorp_free(right);
            leaf.expand_and_retrain(INIT_DENSITY);
            stats.num_expansions++;
            return;
        }

        // Check if parent model predicts left vs right cleanly inside [first_slot, first_slot + span)
        if (span >= 2) {
            // Sideways split inside parent's duplicated pointer span!
            int half = span >> 1;
            int split_slot = first_slot + half;
            // Align parent model boundary so right.min_key maps >= split_slot
            int pred_r_min = parent.predict_child_idx(right.min_key);
            int pred_l_max = parent.predict_child_idx(left.max_key);
            if (pred_l_max < split_slot && pred_r_min >= split_slot) {
                for (int i = first_slot; i < split_slot; i++) parent.children[i] = &left.hdr;
                for (int i = split_slot; i < first_slot + span; i++) parent.children[i] = &right.hdr;
                left.hdr.duplication_factor = cast(short)half;
                right.hdr.duplication_factor = cast(short)(span - half);
                leaf.free_storage();
                glorp_free(leaf);
                stats.num_sideways_splits++;
                return;
            }
        }

        // Try expanding parent fanout if below MAX_FANOUT and key separation allows
        if (span == 1 && parent.num_children < MAX_FANOUT) {
            if (parent.expand_children()) {
                stats.num_model_expands++;
                if (parent.find_child_span(&leaf.hdr, first_slot, span) && span >= 2) {
                    int half = span >> 1;
                    int split_slot = first_slot + half;
                    int pred_r_min = parent.predict_child_idx(right.min_key);
                    int pred_l_max = parent.predict_child_idx(left.max_key);
                    if (pred_l_max < split_slot && pred_r_min >= split_slot) {
                        for (int i = first_slot; i < split_slot; i++) parent.children[i] = &left.hdr;
                        for (int i = split_slot; i < first_slot + span; i++) parent.children[i] = &right.hdr;
                        left.hdr.duplication_factor = cast(short)half;
                        right.hdr.duplication_factor = cast(short)(span - half);
                        leaf.free_storage();
                        glorp_free(leaf);
                        stats.num_sideways_splits++;
                        return;
                    }
                }
            }
        }

        // Downwards split: replace `leaf` span in parent with a fresh 2-child AlexModelNode!
        AlexModelNode* sub = cast(AlexModelNode*)glorp_malloc(AlexModelNode.sizeof);
        sub.init_model(2, left.min_key, right.max_key);
        sub.hdr.model.pivot = left.max_key;
        sub.hdr.model.a = 1.0;
        sub.hdr.model.b = 0.0;
        sub.children[0] = &left.hdr;
        sub.children[1] = &right.hdr;
        sub.hdr.duplication_factor = cast(short)span;

        for (int i = first_slot; i < first_slot + span; i++) {
            parent.children[i] = &sub.hdr;
        }
        leaf.free_storage();
        glorp_free(leaf);
        stats.num_downwards_splits++;
    }

    void insert(long key, ulong val) {
        stats.num_inserts++;
        for (int attempt = 0; attempt < 4; attempt++) {
            AlexModelNode*[MAX_TREE_DEPTH] path;
            int[MAX_TREE_DEPTH] slots;
            int depth = 0;
            AlexDataNode* leaf = find_leaf(key, path.ptr, slots.ptr, depth);
            if (!leaf) return;

            ulong s0 = leaf.local_shifts;
            ulong e0 = leaf.local_exp_iters;
            InsertStatus st = leaf.insert(key, val);
            stats.total_shifts += (leaf.local_shifts - s0);
            stats.total_exp_iters += (leaf.local_exp_iters - e0);

            if (st == InsertStatus.OK || st == InsertStatus.UPDATED) {
                return;
            } else if (st == InsertStatus.NEED_EXPAND) {
                leaf.expand_and_retrain(INIT_DENSITY);
                stats.num_expansions++;
            } else {
                split_data_node(leaf, path.ptr, slots.ptr, depth);
            }
        }
    }

    bool verify_node(AlexNodeHeader* node, ref long prev_max, ref bool has_prev,
                     ref int total_keys, ref ulong hash_out) {
        if (!node) return false;
        if (node.is_leaf) {
            AlexDataNode* leaf = cast(AlexDataNode*)node;
            int cnt = 0;
            if (!leaf.verify_sorted(cnt, hash_out)) return false;
            if (cnt > 0) {
                if (has_prev && leaf.min_key <= prev_max) return false;
                prev_max = leaf.max_key;
                has_prev = true;
            }
            total_keys += cnt;
            return true;
        }
        AlexModelNode* mn = cast(AlexModelNode*)node;
        AlexNodeHeader* prev_child = null;
        for (int i = 0; i < mn.num_children; i++) {
            AlexNodeHeader* ch = mn.children[i];
            if (ch != prev_child) {
                if (!verify_node(ch, prev_max, has_prev, total_keys, hash_out)) return false;
                prev_child = ch;
            }
        }
        return true;
    }

    bool verify_tree(ref int total_keys, ref ulong hash_out) {
        long prev_max = long.min;
        bool has_prev = false;
        total_keys = 0;
        return verify_node(root, prev_max, has_prev, total_keys, hash_out);
    }
}
