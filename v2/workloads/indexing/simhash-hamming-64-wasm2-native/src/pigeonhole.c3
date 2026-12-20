module pigeonhole;
import simhash;

const usz MAX_DOCS = 1024;

struct PermEntry {
    ulong rot_sig;
    ulong orig_sig;
    uint doc_id;
}

struct PigeonholeIndex {
    usz n_docs;
    ulong[MAX_DOCS] signatures;
    PermEntry[MAX_DOCS][4] tables;
    uint[MAX_DOCS] seen_gen;
    uint gen_counter;
    ulong candidates_checked;
}

fn ulong rotl64(ulong x, uint r) {
    if (r == 0) return x;
    return (x << r) | (x >> (64 - r));
}

fn bool entry_less(PermEntry* a, PermEntry* b) {
    if (a.rot_sig != b.rot_sig) return a.rot_sig < b.rot_sig;
    return a.doc_id < b.doc_id;
}

fn void sort_table(PermEntry* arr, int lo, int hi) {
    if (lo >= hi) return;
    PermEntry pivot = arr[lo + ((hi - lo) >> 1)];
    int i = lo;
    int j = hi;
    while (i <= j) {
        while (entry_less(&arr[i], &pivot)) i++;
        while (entry_less(&pivot, &arr[j])) j--;
        if (i <= j) {
            PermEntry tmp = arr[i];
            arr[i] = arr[j];
            arr[j] = tmp;
            i++;
            j--;
        }
    }
    if (lo < j) sort_table(arr, lo, j);
    if (i < hi) sort_table(arr, i, hi);
}

fn void index_init(PigeonholeIndex* idx) {
    idx.n_docs = 0;
    idx.gen_counter = 1;
    idx.candidates_checked = 0;
    for (usz i = 0; i < MAX_DOCS; i++) {
        idx.seen_gen[i] = 0;
    }
}

fn void index_build(PigeonholeIndex* idx, ulong* sigs, usz n) {
    idx.n_docs = n;
    for (usz i = 0; i < n; i++) {
        ulong s = sigs[i];
        idx.signatures[i] = s;
        for (uint t = 0; t < 4; t++) {
            idx.tables[t][i].rot_sig = rotl64(s, t * 16);
            idx.tables[t][i].orig_sig = s;
            idx.tables[t][i].doc_id = (uint)i;
        }
    }
    if (n > 1) {
        for (uint t = 0; t < 4; t++) {
            sort_table(&idx.tables[t][0], 0, (int)n - 1);
        }
    }
}

fn usz lower_bound_prefix(PermEntry* arr, usz n, ulong key_min) {
    usz lo = 0;
    usz hi = n;
    while (lo < hi) {
        usz mid = lo + ((hi - lo) >> 1);
        if (arr[mid].rot_sig < key_min) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo;
}

fn usz query_within_hamming3(PigeonholeIndex* idx, ulong query_sig, uint max_dist, uint* out_ids, usz out_cap) {
    idx.gen_counter += 1;
    uint cur_gen = idx.gen_counter;
    usz out_len = 0;

    for (uint t = 0; t < 4; t++) {
        ulong rot_q = rotl64(query_sig, t * 16);
        ulong prefix = rot_q >> 48;
        ulong key_min = prefix << 48;

        PermEntry* tab = &idx.tables[t][0];
        usz pos = lower_bound_prefix(tab, idx.n_docs, key_min);

        while (pos < idx.n_docs && (tab[pos].rot_sig >> 48) == prefix) {
            idx.candidates_checked += 1;
            uint doc_id = tab[pos].doc_id;
            if (idx.seen_gen[doc_id] != cur_gen) {
                idx.seen_gen[doc_id] = cur_gen;
                if (simhash::hamming64(tab[pos].orig_sig, query_sig) <= max_dist) {
                    if (out_len < out_cap) {
                        out_ids[out_len] = doc_id;
                        out_len += 1;
                    }
                }
            }
            pos += 1;
        }
    }

    // Sort output IDs ascending for deterministic comparison and hashing
    for (usz i = 1; i < out_len; i++) {
        uint v = out_ids[i];
        int j = (int)i - 1;
        while (j >= 0 && out_ids[j] > v) {
            out_ids[j + 1] = out_ids[j];
            j--;
        }
        out_ids[j + 1] = v;
    }
    return out_len;
}
