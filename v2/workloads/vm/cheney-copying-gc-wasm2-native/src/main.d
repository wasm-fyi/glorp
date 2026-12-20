module main;
import heap;
import gc;
import mutator;

extern(C) @nogc nothrow:

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memmove(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

private ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

ulong benchmark() {
    gc_init();
    ulong h = 14695981039346656037UL;

    // 1. Long-lived binary tree (depth 10 = 2047 nodes) + cyclic ring (64 nodes) + shared diamond DAG (48 levels)
    int r_long_tree = build_tree_rooted(10, 1);
    int r_ring = build_cyclic_ring(64);
    int r_dag = build_shared_dag(48);
    if (g_gc.oom) return 0xDEAD0001UL;

    // Capture initial golden hashes before GC churn
    uint tree_nodes0 = 0;
    ulong tree_hash0 = verify_and_hash_tree(cast(const(ObjPair)*)get_root(r_long_tree), 10, tree_nodes0);
    if (tree_nodes0 != 2047) return 0xDEAD0002UL;

    ulong ring_sum0 = 0;
    if (!verify_cyclic_ring(get_root(r_ring), 64, ring_sum0)) return 0xDEAD0003UL;

    ulong dag_hash0 = 0;
    if (!verify_shared_dag(get_root(r_dag), 48, dag_hash0)) return 0xDEAD0004UL;

    // 2. High-garbage-ratio churn across 28 epochs (forces many Cheney semi-space flips!)
    for (int epoch = 0; epoch < 28; epoch++) {
        int saved = g_gc.root_top;

        // Allocate medium transient tree (depth 9 = 1023 nodes)
        int r_tmp_tree = build_tree_rooted(9, epoch + 7);
        // Allocate transient ref array of mixed records & byte buffers
        int r_tmp_arr = push_root(alloc_ref_array(32));
        for (int j = 0; j < 32; j++) {
            ObjHeader* rec = alloc_record(2, 1, cast(uint)(epoch * 32 + j));
            int r_rec = push_root(rec);
            ObjHeader* blob = alloc_bytes(cast(uint)(40 + (j & 15) * 8), cast(uint)(epoch * 131 + j));
            ObjHeader* rec_now = cast(ObjHeader*)get_root(r_rec);
            record_scalar_slots(rec_now)[0] = epoch;
            record_scalar_slots(rec_now)[1] = j * j;
            record_ref_slots(rec_now)[0] = blob;
            void** arr_slots = ref_array_slots(cast(ObjHeader*)get_root(r_tmp_arr));
            arr_slots[j] = rec_now;
            pop_roots(r_rec);
        }
        if (g_gc.oom) return 0xDEAD0005UL;

        uint tmp_cnt = 0;
        ulong tmp_h = verify_and_hash_tree(cast(const(ObjPair)*)get_root(r_tmp_tree), 9, tmp_cnt);
        if (tmp_cnt != 1023) return 0xDEAD0006UL;
        h = fnv64(h, tmp_h);

        // Drop transient allocations
        pop_roots(saved);

        if ((epoch & 3) == 3) {
            gc_collect();
        }
    }

    // Final explicit collection
    gc_collect();

    // 3. Re-verify all long-lived structures survived intact in the current from_space
    uint tree_nodes1 = 0;
    ulong tree_hash1 = verify_and_hash_tree(cast(const(ObjPair)*)get_root(r_long_tree), 10, tree_nodes1);
    if (tree_nodes1 != tree_nodes0 || tree_hash1 != tree_hash0) return 0xDEAD0007UL;

    ulong ring_sum1 = 0;
    if (!verify_cyclic_ring(get_root(r_ring), 64, ring_sum1) || ring_sum1 != ring_sum0) return 0xDEAD0008UL;

    ulong dag_hash1 = 0;
    if (!verify_shared_dag(get_root(r_dag), 48, dag_hash1) || dag_hash1 != dag_hash0) return 0xDEAD0009UL;

    if (g_gc.flips < 8 || g_gc.fwd_hits == 0 || g_gc.bytes_reclaimed == 0) return 0xDEAD000AUL;

    h = fnv64(h, tree_hash1);
    h = fnv64(h, ring_sum1);
    h = fnv64(h, dag_hash1);
    h = fnv64(h, cast(ulong)g_gc.flips);
    h = fnv64(h, cast(ulong)g_gc.fwd_hits);
    h = fnv64(h, g_gc.objects_copied);
    h = fnv64(h, g_gc.bytes_copied);
    h = fnv64(h, g_gc.bytes_reclaimed);
    h = fnv64(h, g_gc.total_allocated);

    return h;
}
