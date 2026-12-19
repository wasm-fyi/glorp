module main;

import types;
import remset;
import gc;
import mutator;

gc::ImmixHeap g_heap;

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    gc::heap_init(&g_heap);

    // Persistent root slots across epochs
    types::ObjHeader*[8] persistent_trees;
    types::ObjHeader*[16] live_arrays;
    for (uint i = 0; i < 8; i++) {
        persistent_trees[i] = null;
        remset::roots_push(&g_heap.roots, &persistent_trees[i]);
    }
    for (uint i = 0; i < 16; i++) {
        live_arrays[i] = null;
        remset::roots_push(&g_heap.roots, &live_arrays[i]);
    }

    ulong h = 14695981039346656037;

    // Epoch loop: builds persistent trees, mutates mature nodes via write barriers,
    // churns pointer arrays (128B+ multi-line objects) & ephemeral closures to force
    // minor GCs, line-recycling, major mark-region sweeps, and opportunistic evacuation!
    for (uint epoch = 0; epoch < 6; epoch++) {
        uint slot = epoch & 7;
        persistent_trees[slot] = mutator::build_bst(&g_heap, 5, (epoch + 1) * 100, (ulong)(epoch * 97 + 13));
        if (persistent_trees[slot] == null) return 0xDEAD0001;

        // Allocate 16 variable-size pointer arrays, then drop every odd one (checkerboard line holes!)
        for (uint j = 0; j < 16; j++) {
            uint cap = 16 + ((j + epoch) & 7) * 8; // spans 1..3 Immix 128B lines
            live_arrays[j] = mutator::alloc_ptr_array(&g_heap, cap, epoch * 1000 + j * 10, (ulong)(j * 31 + epoch));
            if (live_arrays[j] == null) return 0xDEAD0002;
        }
        // Drop half of live_arrays to create fragmented line holes across mature/nursery blocks
        for (uint j = 1; j < 16; j += 2) {
            live_arrays[j] = null;
        }

        // High-churn ephemeral closure waves
        for (uint w = 0; w < 180; w++) {
            types::ObjHeader* tmp = mutator::alloc_closure_chain(&g_heap, 5, w * 10);
            if ((w & 15) == 0 && persistent_trees[slot] != null) {
                // Mutate mature tree leaf with a newly allocated nursery node -> exercises write barrier & remset!
                types::BinNode* root_node = (types::BinNode*)persistent_trees[slot];
                types::ObjHeader* fresh = mutator::alloc_blob(&g_heap, 9000 + w, (ulong)w);
                if (root_node.right != null) {
                    types::BinNode* rchild = (types::BinNode*)root_node.right;
                    gc::gc_write_barrier(&g_heap, (types::ObjHeader*)rchild, &rchild.left, fresh);
                }
            }
            if ((w & 63) == 63) {
                h = fnv1a64(h, gc::gc_hash_subgraph(&g_heap, tmp, 6));
            }
        }

        // Force major GC on epoch 2 and epoch 5 to exercise full mark-region & evacuation
        if (epoch == 2 || epoch == 5) {
            gc::gc_major(&g_heap);
        }

        // Verify persistent live tree & array reachability integrity
        for (uint i = 0; i < 8; i++) {
            if (persistent_trees[i] != null) {
                h = fnv1a64(h, gc::gc_hash_subgraph(&g_heap, persistent_trees[i], 8));
            }
        }
        for (uint j = 0; j < 16; j += 2) {
            if (live_arrays[j] != null) {
                h = fnv1a64(h, g_heap.types_tbl[types::TY_PTR_ARRAY].hash_fn(live_arrays[j]));
            }
        }
    }

    if (g_heap.minor_gcs == 0 || g_heap.major_gcs == 0 || g_heap.simd_hole_scans == 0) {
        return 0xDEAD0003;
    }

    h = fnv1a64(h, g_heap.bytes_allocated);
    h = fnv1a64(h, g_heap.objects_allocated);
    h = fnv1a64(h, g_heap.minor_gcs);
    h = fnv1a64(h, g_heap.major_gcs);
    h = fnv1a64(h, g_heap.evacuations);
    h = fnv1a64(h, g_heap.objects_evacuated);
    h = fnv1a64(h, g_heap.write_barriers_fired);
    return h;
}
