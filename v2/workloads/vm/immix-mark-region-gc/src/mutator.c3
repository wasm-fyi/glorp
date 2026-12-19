module mutator;

import types;
import remset;
import gc;

fn types::ObjHeader* alloc_blob(gc::ImmixHeap* h, uint id, ulong seed) {
    types::BlobObj* b = (types::BlobObj*)gc::gc_alloc(h, types::TY_BLOB, types::BLOB_SIZE, id);
    if (b == null) return null;
    b.seed = seed;
    b.checksum = seed * 0x9e3779b97f4a7c15 + (ulong)id;
    return (types::ObjHeader*)b;
}

fn types::ObjHeader* build_bst(gc::ImmixHeap* h, uint depth, uint id_base, ulong seed) {
    if (depth == 0) return null;

    uint mark = remset::roots_mark(&h.roots);
    types::ObjHeader* left = build_bst(h, depth - 1, id_base * 2, seed ^ 0x1111);
    remset::roots_push(&h.roots, &left);

    types::ObjHeader* right = build_bst(h, depth - 1, id_base * 2 + 1, seed ^ 0x2222);
    remset::roots_push(&h.roots, &right);

    types::BinNode* node = (types::BinNode*)gc::gc_alloc(h, types::TY_BINNODE, types::BINNODE_SIZE, id_base);
    if (node != null) {
        node.left = left;
        node.right = right;
        node.weight = (ulong)id_base + seed;
    }
    remset::roots_restore(&h.roots, mark);
    return (types::ObjHeader*)node;
}

fn types::ObjHeader* alloc_ptr_array(gc::ImmixHeap* h, uint cap, uint val_id, ulong seed) {
    uint bytes = types::PTR_ARRAY_HDR_SIZE + cap * types::UPTR_SIZE;
    types::PtrArray* arr = (types::PtrArray*)gc::gc_alloc(h, types::TY_PTR_ARRAY, bytes, val_id);
    if (arr == null) return null;
    arr.len = 0;
    arr.cap = cap;
    types::ObjHeader** elems = (types::ObjHeader**)((uptr)arr + types::PTR_ARRAY_HDR_SIZE);
    for (uint i = 0; i < cap; i++) elems[i] = null;

    uint mark = remset::roots_mark(&h.roots);
    types::ObjHeader* arr_obj = (types::ObjHeader*)arr;
    remset::roots_push(&h.roots, &arr_obj);

    for (uint i = 0; i < cap; i++) {
        // Allocate medium and small mixed objects to create 128B line fragmentation
        types::ObjHeader* elem = alloc_blob(h, val_id + i, seed + (ulong)i);
        arr = (types::PtrArray*)arr_obj;
        elems = (types::ObjHeader**)((uptr)arr + types::PTR_ARRAY_HDR_SIZE);
        gc::gc_write_barrier(h, arr_obj, &elems[i], elem);
        arr.len++;
    }

    remset::roots_restore(&h.roots, mark);
    return arr_obj;
}

fn types::ObjHeader* alloc_closure_chain(gc::ImmixHeap* h, uint len, uint id_base) {
    types::ObjHeader* cur = null;
    uint mark = remset::roots_mark(&h.roots);
    remset::roots_push(&h.roots, &cur);

    for (uint i = 0; i < len; i++) {
        types::ObjHeader* blob = alloc_blob(h, id_base + i, (ulong)(i * 37 + 5));
        uint m2 = remset::roots_mark(&h.roots);
        remset::roots_push(&h.roots, &blob);

        types::ClosureEnv* env = (types::ClosureEnv*)gc::gc_alloc(h, types::TY_CLOSURE, types::CLOSURE_SIZE, id_base + i);
        if (env != null) {
            env.parent_env = cur;
            env.fn_code = blob;
            env.num_upvals = 2;
            env.upvals[0] = blob;
            env.upvals[1] = cur;
            env.upvals[2] = null;
            env.upvals[3] = null;
            cur = (types::ObjHeader*)env;
        }
        remset::roots_restore(&h.roots, m2);
    }

    remset::roots_restore(&h.roots, mark);
    return cur;
}
