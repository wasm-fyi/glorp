module topk;

struct TopKEntry {
    uint idx;
    float val;
}

fn void heap_sift_down(TopKEntry* heap, uint size, uint i) {
    while (true) {
        uint smallest = i;
        uint left = (i << 1) + 1;
        uint right = left + 1;
        if (left < size && heap[left].val < heap[smallest].val) smallest = left;
        if (right < size && heap[right].val < heap[smallest].val) smallest = right;
        if (smallest == i) break;
        TopKEntry tmp = heap[i];
        heap[i] = heap[smallest];
        heap[smallest] = tmp;
        i = smallest;
    }
}

/*
 * Selects up to k largest positive (> 0) entries from pre_acts[0..n_features-1]
 * using an O(n log k) min-heap, then sorts selected entries descending by value.
 */
fn uint select_topk_relu(float* pre_acts, uint n_features, uint k, TopKEntry* out_entries) {
    uint count = 0;
    for (uint i = 0; i < n_features; i++) {
        float v = pre_acts[i];
        if (v <= 0.0f) continue;
        if (count < k) {
            out_entries[count].idx = i;
            out_entries[count].val = v;
            count++;
            if (count == k) {
                /* Heapify bottom-up */
                for (int p = (int)(k >> 1) - 1; p >= 0; p--) {
                    heap_sift_down(out_entries, k, (uint)p);
                }
            }
        } else if (v > out_entries[0].val) {
            out_entries[0].idx = i;
            out_entries[0].val = v;
            heap_sift_down(out_entries, k, 0);
        }
    }

    /* Sort selected top-K entries descending for canonical ordering */
    for (uint i = 1; i < count; i++) {
        TopKEntry key = out_entries[i];
        int j = (int)i - 1;
        while (j >= 0 && (out_entries[j].val < key.val ||
               (out_entries[j].val == key.val && out_entries[j].idx > key.idx))) {
            out_entries[j + 1] = out_entries[j];
            j--;
        }
        out_entries[j + 1] = key;
    }
    return count;
}
