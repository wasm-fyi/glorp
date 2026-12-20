module dict_gen;

import dat : KeySlice;

extern(C) @nogc nothrow:

enum uint MAX_DICT_WORDS = 1600;
enum uint WORD_BUF_SIZE  = 32_768;

struct DictCorpus {
    ubyte[WORD_BUF_SIZE] buf;
    uint buf_used;
    KeySlice[MAX_DICT_WORDS] entries;
    uint count;
}

private immutable string[16] PREFIXES = [
    "sys_", "net_", "db_", "idx_", "fs_", "vm_", "gc_", "io_",
    "mem_", "tx_", "rpc_", "kv_", "ast_", "ir_", "jit_", "sec_"
];

private immutable string[20] ROOTS = [
    "alloc", "block", "cache", "decode", "encode",
    "flush", "graph", "hash", "index", "join",
    "kernel", "lookup", "merge", "node", "offset",
    "parse", "query", "rank", "scan", "trie"
];

private immutable string[8] SUFFIXES = [
    "", "_fast", "_v2", "_impl", "_map", "_pool", "_sync", "_table"
];

private int cmp_slice(const KeySlice* a, const KeySlice* b) {
    uint min_len = (a.len < b.len) ? a.len : b.len;
    for (uint i = 0; i < min_len; i++) {
        if (a.ptr[i] != b.ptr[i]) {
            return (a.ptr[i] < b.ptr[i]) ? -1 : 1;
        }
    }
    if (a.len < b.len) return -1;
    if (a.len > b.len) return 1;
    return 0;
}

private void sort_entries(KeySlice* arr, uint n) {
    // Shell sort (deterministic, in-place, @nogc)
    for (uint gap = n / 2; gap > 0; gap /= 2) {
        for (uint i = gap; i < n; i++) {
            KeySlice tmp = arr[i];
            uint j = i;
            while (j >= gap && cmp_slice(&arr[j - gap], &tmp) > 0) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

void generate_corpus(DictCorpus* c, uint* out_static_count) {
    c.buf_used = 0;
    c.count = 0;

    // Generate 16 * 20 * 4 = 1280 structured identifier words (sorted subset for static build)
    // plus 256 dynamic words appended afterwards for relocation-heavy dynamic insertion.
    int val_id = 1;
    for (uint p = 0; p < 16; p++) {
        for (uint r = 0; r < 20; r++) {
            for (uint s = 0; s < 5; s++) {
                if (c.count >= MAX_DICT_WORDS) break;
                uint start = c.buf_used;
                string ps = PREFIXES[p];
                string rs = ROOTS[r];
                string ss = SUFFIXES[s];

                for (size_t k = 0; k < ps.length; k++) c.buf[c.buf_used++] = cast(ubyte)ps[k];
                for (size_t k = 0; k < rs.length; k++) c.buf[c.buf_used++] = cast(ubyte)rs[k];
                for (size_t k = 0; k < ss.length; k++) c.buf[c.buf_used++] = cast(ubyte)ss[k];

                if (s == 4) {
                    // Add a numeric suffix variant for the 5th suffix to exercise deep shared branches
                    c.buf[c.buf_used++] = cast(ubyte)('0' + ((p + r) % 10));
                    c.buf[c.buf_used++] = cast(ubyte)('a' + ((p * 3 + r) % 26));
                }

                uint len = c.buf_used - start;
                c.entries[c.count++] = KeySlice(&c.buf[start], len, val_id++);
            }
        }
    }

    // First 1200 sorted for bulk build; remaining 400 kept for dynamic relocation inserts
    uint static_cnt = (c.count > 1200) ? 1200 : c.count;
    sort_entries(c.entries.ptr, static_cnt);
    *out_static_count = static_cnt;
}
