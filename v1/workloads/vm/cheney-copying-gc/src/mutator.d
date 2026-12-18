module mutator;
import heap;
import gc;

extern(C) @nogc nothrow:

// Build a binary tree of ObjPair nodes of given depth using GC root slots for safe recursion
int build_tree_rooted(int depth, int tag_seed) {
    if (depth <= 0) {
        ObjPair* leaf = alloc_pair(tag_seed, -1, -1);
        return push_root(leaf);
    }
    int r_left = build_tree_rooted(depth - 1, tag_seed * 2 + 1);
    int r_right = build_tree_rooted(depth - 1, tag_seed * 2 + 2);
    ObjPair* node = alloc_pair(tag_seed, r_left, r_right);
    // Replace r_left/r_right with single node root to keep root stack compact
    pop_roots(r_left);
    return push_root(node);
}

ulong verify_and_hash_tree(const(ObjPair)* node, int expected_depth, ref uint node_count) {
    if (node is null) return 0UL;
    if (!in_from_space(node)) return 0xDEAD_BAD1UL;
    node_count++;
    ulong h = cast(ulong)node.head.aux * 0x9E3779B97F4A7C15UL;
    if (expected_depth <= 0) {
        if (node.car !is null || node.cdr !is null) return 0xDEAD_BAD2UL;
        return h ^ 1UL;
    }
    if (node.car is null || node.cdr is null) return 0xDEAD_BAD3UL;
    uint lc = 0, rc = 0;
    ulong lh = verify_and_hash_tree(cast(const(ObjPair)*)node.car, expected_depth - 1, lc);
    ulong rh = verify_and_hash_tree(cast(const(ObjPair)*)node.cdr, expected_depth - 1, rc);
    node_count += lc + rc;
    return h ^ (lh * 1099511628211UL) ^ (rh * 6364136223846793005UL);
}

// Build a cyclic doubly-linked ring of N OBJ_RECORD(1 scalar, 2 refs: next/prev)
int build_cyclic_ring(int n) {
    int base_top = g_gc.root_top;
    int r_arr = push_root(alloc_ref_array(cast(uint)n));
    for (int i = 0; i < n; i++) {
        ObjHeader* rec = alloc_record(1, 2, cast(uint)(100 + i));
        record_scalar_slots(rec)[0] = i * 17 + 3;
        void** arr_slots = ref_array_slots(cast(ObjHeader*)get_root(r_arr));
        arr_slots[i] = rec;
    }
    ObjHeader* arr = cast(ObjHeader*)get_root(r_arr);
    void** slots = ref_array_slots(arr);
    for (int i = 0; i < n; i++) {
        ObjHeader* cur = cast(ObjHeader*)slots[i];
        ObjHeader* nxt = cast(ObjHeader*)slots[(i + 1) % n];
        ObjHeader* prv = cast(ObjHeader*)slots[(i + n - 1) % n];
        void** rslots = record_ref_slots(cur);
        rslots[0] = nxt;
        rslots[1] = prv;
    }
    void* head = slots[0];
    pop_roots(base_top);
    return push_root(head);
}

bool verify_cyclic_ring(void* head, int n, out ulong ring_sum) {
    ring_sum = 0;
    ObjHeader* cur = cast(ObjHeader*)head;
    for (int i = 0; i < n; i++) {
        if (cur is null || !in_from_space(cur)) return false;
        if ((cur.hdr & KIND_MASK) != OBJ_RECORD) return false;
        int sc = record_scalar_slots(cur)[0];
        if (sc != i * 17 + 3) return false;
        ring_sum += cast(ulong)sc;
        void** rslots = record_ref_slots(cur);
        ObjHeader* nxt = cast(ObjHeader*)rslots[0];
        ObjHeader* prv = cast(ObjHeader*)rslots[1];
        if (!in_from_space(nxt) || !in_from_space(prv)) return false;
        // Verify reciprocal back-pointer
        if (record_ref_slots(nxt)[1] !is cur) return false;
        cur = nxt;
    }
    return cur is head;
}

// Build a shared diamond DAG where multiple parents alias the same child (exercises FORWARDED cache hits)
int build_shared_dag(int levels) {
    int base_top = g_gc.root_top;
    int r_cur = push_root(alloc_bytes(32, 0xCAFEBABEu));
    for (int lvl = 0; lvl < levels; lvl++) {
        // Two parent pairs both pointing to same child (diamond!)
        ObjPair* p1 = alloc_pair(lvl * 2 + 1, r_cur, r_cur);
        int r_p1 = push_root(p1);
        ObjPair* p2 = alloc_pair(lvl * 2 + 2, r_cur, r_cur);
        int r_p2 = push_root(p2);
        ObjPair* top = alloc_pair(lvl * 100, r_p1, r_p2);
        pop_roots(base_top);
        r_cur = push_root(top);
    }
    return r_cur;
}

bool verify_shared_dag(void* root, int levels, out ulong digest) {
    digest = 0;
    void* cur = root;
    for (int lvl = levels - 1; lvl >= 0; lvl--) {
        if (cur is null || !in_from_space(cur)) return false;
        ObjPair* top = cast(ObjPair*)cur;
        if (top.head.aux != cast(uint)(lvl * 100)) return false;
        ObjPair* p1 = cast(ObjPair*)top.car;
        ObjPair* p2 = cast(ObjPair*)top.cdr;
        if (!in_from_space(p1) || !in_from_space(p2)) return false;
        // Diamond sharing invariant: p1.car == p1.cdr == p2.car == p2.cdr
        if (p1.car !is p1.cdr || p1.car !is p2.car || p2.car !is p2.cdr) return false;
        digest = (digest * 1099511628211UL) ^ cast(ulong)top.head.aux ^ cast(ulong)p1.head.aux;
        cur = p1.car;
    }
    if (cur is null || !in_from_space(cur)) return false;
    ObjHeader* leaf = cast(ObjHeader*)cur;
    if ((leaf.hdr & KIND_MASK) != OBJ_BYTES || leaf.aux != 32) return false;
    ubyte* d = bytes_data(leaf);
    for (uint i = 0; i < 32; i++) {
        digest = (digest * 1099511628211UL) ^ cast(ulong)d[i];
    }
    return true;
}
