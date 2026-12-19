module graph_mutator;

import gc_heap;

struct GraphNode {
    uint left;
    uint right;
    uint cycle;
    uint id;
    uint payload0;
    uint payload1;
    uint decoy_addr;
    uint checksum;
}

fn ulong fnv64(ulong h, ulong v) @inline {
    return (h ^ v) * 1099511628211ul;
}

fn uint next_rng(uint* s) @inline {
    *s = (*s) * 1664525u + 1013904223u;
    return *s;
}

fn bool verify_gc_kat(gc_heap::GcHeap* heap) {
    // 1. Cyclic 4-node ring + interior pointer test + decoy integer test
    uint base_top = heap.root_top;
    GraphNode*[4] ring;
    for (uint i = 0; i < 4; i++) {
        ring[i] = (GraphNode*)heap.alloc(32, 100 + i);
        if (ring[i] == null) return false;
        ring[i].id = 0xAA00 + i;
        ring[i].payload0 = (i + 1) * 111;
        ring[i].decoy_addr = 0x7FFF0000 + i; // out-of-arena decoy
    }
    for (uint i = 0; i < 4; i++) {
        ring[i].cycle = (uint)(usz)ring[(i + 1) & 3];
    }
    // Root only ring[0] via an interior pointer (&ring[0].checksum, offset 28 -> 2nd payload granule) + push a decoy scalar
    heap.push_root((uint)(usz)&ring[0].checksum);
    heap.push_root(0x12345678u);

    // Allocate unreachable garbage nodes
    for (uint g = 0; g < 40; g++) {
        GraphNode* junk = (GraphNode*)heap.alloc(128, 999);
        if (junk == null) return false;
        junk.id = g;
    }

    heap.collect();
    if (heap.stats.reclaimed_objs < 35) return false;
    if (heap.stats.interior_marks == 0) return false;

    // Verify all 4 ring nodes survived intact
    GraphNode* cur = ring[0];
    for (uint i = 0; i < 4; i++) {
        if (cur.id != 0xAA00 + i || cur.payload0 != (i + 1) * 111) return false;
        cur = (GraphNode*)(usz)cur.cycle;
    }
    if (cur != ring[0]) return false;

    heap.pop_roots(base_top);
    heap.collect();
    return true;
}

fn GraphNode* build_dag_layer(gc_heap::GcHeap* heap, uint depth, uint seed) {
    if (depth == 0) {
        GraphNode* leaf = (GraphNode*)heap.alloc(32, 1);
        if (leaf == null) return null;
        leaf.id = seed;
        leaf.payload0 = seed ^ 0x55AA55AA;
        leaf.payload1 = seed * 2654435761u;
        leaf.checksum = leaf.payload0 ^ leaf.payload1;
        return leaf;
    }
    GraphNode* l = build_dag_layer(heap, depth - 1, seed * 3 + 1);
    if (l == null) return null;
    uint r_l = heap.push_root((uint)(usz)l);

    GraphNode* r = build_dag_layer(heap, depth - 1, seed * 3 + 2);
    if (r == null) {
        heap.pop_roots(r_l);
        return null;
    }
    uint r_r = heap.push_root((uint)(usz)r);

    GraphNode* node = (GraphNode*)heap.alloc(64, 2);
    if (node != null) {
        node.left = heap.root_stack[r_l];
        node.right = heap.root_stack[r_r];
        node.id = seed;
        node.payload0 = depth;
        node.payload1 = seed ^ 0xCAFEBABE;
        node.checksum = node.id ^ node.payload0 ^ node.payload1;
    }
    heap.pop_roots(r_l);
    return node;
}

fn ulong hash_dag(GraphNode* n, ulong h, uint depth_left) {
    if (n == null || depth_left == 0) return h;
    h = fnv64(h, (ulong)n.id);
    h = fnv64(h, (ulong)n.payload0);
    h = fnv64(h, (ulong)n.payload1);
    if (n.left != 0) h = hash_dag((GraphNode*)(usz)n.left, h, depth_left - 1);
    if (n.right != 0) h = hash_dag((GraphNode*)(usz)n.right, h, depth_left - 1);
    return h;
}

fn ulong run_workload(gc_heap::GcHeap* heap) {
    heap.reset();
    if (!verify_gc_kat(heap)) return 0xDEAD0001ul;

    ulong h = 14695981039346656037ul;
    uint rng = 0x9E3779B9u;

    // Maintain 12 persistent cyclic/DAG root slots across intense allocation churn
    const uint NUM_ROOT_SLOTS = 12;
    uint[NUM_ROOT_SLOTS] root_slots;
    for (uint i = 0; i < NUM_ROOT_SLOTS; i++) {
        GraphNode* dag = build_dag_layer(heap, 3, 0x100 + i * 19);
        if (dag == null) return 0xDEAD0002ul;
        // Connect cyclic self-back-edge on root
        dag.cycle = (uint)(usz)dag;
        root_slots[i] = heap.push_root((uint)(usz)dag);
    }

    // Also keep 16 decoy integers on the root stack to exercise conservative filtering
    for (uint d = 0; d < 16; d++) {
        heap.push_root(0x10000000u + d * 0x10101u);
    }

    // Churn loop: allocate mixed size classes (16B .. 480B) to force multiple
    // conservative mark-sweep collections and free-block coalescing.
    for (uint iter = 0; iter < 320; iter++) {
        uint r = next_rng(&rng);
        for (uint k = 0; k < 8; k++) {
            uint blk_bytes = 24 + ((next_rng(&rng) >> 16) % 420);
            uint* blk = (uint*)heap.alloc(blk_bytes, iter + k);
            if (blk == null) return 0xDEAD0003ul;
            blk[0] = r ^ k;
            blk[1] = blk_bytes;
            // Deliberately store a false-pointer candidate in some ephemeral blocks
            blk[2] = heap.arena_start_addr() + ((r & 1023u) * 16u) + 4u;
        }

        if ((iter % 16) == 0) {
            uint slot_idx = (iter / 16) % NUM_ROOT_SLOTS;
            GraphNode* fresh = build_dag_layer(heap, 3, r ^ iter);
            if (fresh == null) return 0xDEAD0004ul;
            fresh.cycle = heap.root_stack[root_slots[slot_idx]];
            heap.set_root(root_slots[slot_idx], (uint)(usz)fresh);
        }

        if ((iter % 32) == 31) {
            heap.collect();
            for (uint i = 0; i < NUM_ROOT_SLOTS; i++) {
                GraphNode* root = (GraphNode*)(usz)heap.root_stack[root_slots[i]];
                if (root == null) return 0xDEAD0005ul;
                if (root.checksum != (root.id ^ root.payload0 ^ root.payload1)) return 0xDEAD0006ul;
                h = hash_dag(root, h, 4);
            }
        }
    }

    heap.collect();

    h = fnv64(h, (ulong)heap.stats.collections);
    h = fnv64(h, (ulong)heap.stats.alloc_objs);
    h = fnv64(h, (ulong)heap.stats.reclaimed_objs);
    h = fnv64(h, (ulong)heap.stats.reclaimed_bytes);
    h = fnv64(h, (ulong)heap.stats.coalesced_merges);
    h = fnv64(h, (ulong)heap.stats.splits);
    h = fnv64(h, (ulong)heap.stats.conservative_marks);
    h = fnv64(h, (ulong)heap.stats.interior_marks);
    h = fnv64(h, (ulong)heap.stats.decoy_rejections);
    return h;
}
