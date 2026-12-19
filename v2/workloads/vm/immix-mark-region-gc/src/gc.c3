module gc;

import types;
import remset;

extern fn int simd_find_next_hole(char* line_marks, uint start_line, uint num_lines, uint* out_start, uint* out_end);
extern fn void simd_summarize_block_lines(char* line_marks, uint num_lines, uint* out_marked, uint* out_holes);
extern fn void immix_zero_lines(char* line_marks, uint num_lines);
extern fn void immix_copy_bytes(void* dst, void* src, uint n);

struct AllocatorState {
    int  cur_block;
    uint cur_line;
    uint hole_end_line;
    uptr cursor;
    uptr limit;
}

struct ImmixHeap {
    types::ImmixBlockData[types::MAX_BLOCKS] blocks;
    types::BlockMeta[types::MAX_BLOCKS]      meta;
    types::TypeDesc[types::MAX_TYPE_DESCS]   types_tbl;

    AllocatorState nursery_alloc;
    AllocatorState mature_alloc;

    remset::RootStack     roots;
    remset::RememberedSet remset;
    remset::MarkWorklist  worklist;

    char  mark_epoch;
    bool  evac_mode;
    ulong bytes_allocated;
    ulong objects_allocated;
    ulong minor_gcs;
    ulong major_gcs;
    ulong evacuations;
    ulong objects_evacuated;
    ulong simd_hole_scans;
    ulong write_barriers_fired;
}

fn int block_index_of(ImmixHeap* h, void* ptr) @inline {
    uptr base = (uptr)&h.blocks[0];
    uptr p = (uptr)ptr;
    if (p < base) return -1;
    uptr diff = p - base;
    uint idx = (uint)(diff / types::BLOCK_BYTES);
    if (idx >= types::MAX_BLOCKS) return -1;
    return (int)idx;
}

fn uptr block_start_addr(ImmixHeap* h, int blk) @inline {
    return (uptr)&h.blocks[(uint)blk].bytes[0];
}

fn void mark_object_lines(ImmixHeap* h, types::ObjHeader* obj) {
    int blk = block_index_of(h, obj);
    if (blk < 0) return;
    uptr bstart = block_start_addr(h, blk);
    uptr off_start = (uptr)obj - bstart;
    uptr off_end = off_start + (uptr)obj.size;
    if (off_end > types::BLOCK_BYTES) off_end = types::BLOCK_BYTES;

    uint l0 = (uint)(off_start / types::LINE_BYTES);
    uint l1 = (uint)((off_end - 1) / types::LINE_BYTES);
    for (uint l = l0; l <= l1; l++) {
        h.meta[(uint)blk].line_marks[l] = 1;
    }
}

fn bool is_nursery_obj(ImmixHeap* h, types::ObjHeader* obj) @inline {
    if (obj == null) return false;
    int blk = block_index_of(h, obj);
    if (blk < 0) return false;
    return h.meta[(uint)blk].gen == 0;
}

fn bool alloc_seek_hole_in_block(ImmixHeap* h, AllocatorState* al, int blk, uint start_line, uint min_bytes) {
    uint hs = 0;
    uint he = 0;
    uint scan_from = start_line;
    while (scan_from < types::LINES_PER_BLK) {
        h.simd_hole_scans++;
        if (simd_find_next_hole(&h.meta[(uint)blk].line_marks[0], scan_from, types::LINES_PER_BLK, &hs, &he) == 0) {
            return false;
        }
        uint hole_bytes = (he - hs) * types::LINE_BYTES;
        if (hole_bytes >= min_bytes) {
            uptr base = block_start_addr(h, blk);
            al.cur_block = blk;
            al.cur_line = hs;
            al.hole_end_line = he;
            al.cursor = base + (uptr)hs * types::LINE_BYTES;
            al.limit = base + (uptr)he * types::LINE_BYTES;
            return true;
        }
        scan_from = he;
    }
    return false;
}

fn int acquire_free_block(ImmixHeap* h, char gen) {
    for (uint i = 0; i < types::MAX_BLOCKS; i++) {
        if (h.meta[i].state == types::BLK_FREE) {
            h.meta[i].state = (gen == 0) ? types::BLK_NURSERY : types::BLK_RECYCLABLE;
            h.meta[i].gen = gen;
            h.meta[i].marked_lines = 0;
            h.meta[i].holes = 1;
            h.meta[i].alloc_count = 0;
            immix_zero_lines(&h.meta[i].line_marks[0], types::LINES_PER_BLK);
            return (int)i;
        }
    }
    return -1;
}

fn uint count_free_blocks(ImmixHeap* h) {
    uint n = 0;
    for (uint i = 0; i < types::MAX_BLOCKS; i++) {
        if (h.meta[i].state == types::BLK_FREE) n++;
    }
    return n;
}

fn uint count_nursery_blocks(ImmixHeap* h) {
    uint n = 0;
    for (uint i = 0; i < types::MAX_BLOCKS; i++) {
        if (h.meta[i].state == types::BLK_NURSERY) n++;
    }
    return n;
}

fn void alloc_state_reset(AllocatorState* al) {
    al.cur_block = -1;
    al.cur_line = 0;
    al.hole_end_line = 0;
    al.cursor = 0;
    al.limit = 0;
}

fn void trace_blob(void* ctx, types::ObjHeader* obj, types::TraceSlotFn visit) {
    // Leaf object
}

fn void trace_binnode(void* ctx, types::ObjHeader* obj, types::TraceSlotFn visit) {
    types::BinNode* n = (types::BinNode*)obj;
    if (n.left != null) visit(ctx, &n.left);
    if (n.right != null) visit(ctx, &n.right);
}

fn void trace_closure(void* ctx, types::ObjHeader* obj, types::TraceSlotFn visit) {
    types::ClosureEnv* c = (types::ClosureEnv*)obj;
    if (c.parent_env != null) visit(ctx, &c.parent_env);
    if (c.fn_code != null) visit(ctx, &c.fn_code);
    for (uint i = 0; i < c.num_upvals && i < 4; i++) {
        if (c.upvals[i] != null) visit(ctx, &c.upvals[i]);
    }
}

fn void trace_ptr_array(void* ctx, types::ObjHeader* obj, types::TraceSlotFn visit) {
    types::PtrArray* a = (types::PtrArray*)obj;
    types::ObjHeader** elems = (types::ObjHeader**)((uptr)a + types::PTR_ARRAY_HDR_SIZE);
    for (uint i = 0; i < a.len; i++) {
        if (elems[i] != null) visit(ctx, &elems[i]);
    }
}

fn ulong hash_blob(types::ObjHeader* obj) {
    types::BlobObj* b = (types::BlobObj*)obj;
    return b.checksum ^ (ulong)obj.val_id;
}

fn ulong hash_binnode(types::ObjHeader* obj) {
    types::BinNode* n = (types::BinNode*)obj;
    return n.weight ^ ((ulong)obj.val_id * 1099511628211);
}

fn ulong hash_closure(types::ObjHeader* obj) {
    types::ClosureEnv* c = (types::ClosureEnv*)obj;
    return ((ulong)c.num_upvals << 32) ^ (ulong)obj.val_id;
}

fn ulong hash_ptr_array(types::ObjHeader* obj) {
    types::PtrArray* a = (types::PtrArray*)obj;
    return ((ulong)a.len << 16) ^ (ulong)a.cap ^ (ulong)obj.val_id;
}

fn void heap_init(ImmixHeap* h) {
    for (uint i = 0; i < types::MAX_BLOCKS; i++) {
        h.meta[i].state = types::BLK_FREE;
        h.meta[i].gen = 0;
        h.meta[i].marked_lines = 0;
        h.meta[i].holes = 1;
        h.meta[i].alloc_count = 0;
        immix_zero_lines(&h.meta[i].line_marks[0], types::LINES_PER_BLK);
    }
    alloc_state_reset(&h.nursery_alloc);
    alloc_state_reset(&h.mature_alloc);
    remset::roots_reset(&h.roots);
    h.remset.count = 0;
    remset::worklist_reset(&h.worklist);

    h.types_tbl[types::TY_BLOB]      = { types::TY_BLOB,      &trace_blob,      &hash_blob };
    h.types_tbl[types::TY_BINNODE]   = { types::TY_BINNODE,   &trace_binnode,   &hash_binnode };
    h.types_tbl[types::TY_CLOSURE]   = { types::TY_CLOSURE,   &trace_closure,   &hash_closure };
    h.types_tbl[types::TY_PTR_ARRAY] = { types::TY_PTR_ARRAY, &trace_ptr_array, &hash_ptr_array };

    h.mark_epoch = 1;
    h.evac_mode = false;
    h.bytes_allocated = 0;
    h.objects_allocated = 0;
    h.minor_gcs = 0;
    h.major_gcs = 0;
    h.evacuations = 0;
    h.objects_evacuated = 0;
    h.simd_hole_scans = 0;
    h.write_barriers_fired = 0;
}

fn types::ObjHeader* alloc_mature_internal(ImmixHeap* h, uint aligned_size) {
    AllocatorState* al = &h.mature_alloc;
    if (al.cur_block >= 0 && al.cursor + (uptr)aligned_size <= al.limit) {
        types::ObjHeader* p = (types::ObjHeader*)al.cursor;
        al.cursor += (uptr)aligned_size;
        h.meta[(uint)al.cur_block].alloc_count++;
        return p;
    }

    if (al.cur_block >= 0) {
        if (alloc_seek_hole_in_block(h, al, al.cur_block, al.hole_end_line, aligned_size)) {
            types::ObjHeader* p = (types::ObjHeader*)al.cursor;
            al.cursor += (uptr)aligned_size;
            h.meta[(uint)al.cur_block].alloc_count++;
            return p;
        }
        h.meta[(uint)al.cur_block].state = types::BLK_FULL;
    }

    for (int b = 0; b < (int)types::MAX_BLOCKS; b++) {
        if (h.meta[(uint)b].state == types::BLK_RECYCLABLE && h.meta[(uint)b].gen == 1) {
            if (alloc_seek_hole_in_block(h, al, b, 0, aligned_size)) {
                types::ObjHeader* p = (types::ObjHeader*)al.cursor;
                al.cursor += (uptr)aligned_size;
                h.meta[(uint)b].alloc_count++;
                return p;
            }
            h.meta[(uint)b].state = types::BLK_FULL;
        }
    }

    int nb = acquire_free_block(h, 1);
    if (nb >= 0 && alloc_seek_hole_in_block(h, al, nb, 0, aligned_size)) {
        types::ObjHeader* p = (types::ObjHeader*)al.cursor;
        al.cursor += (uptr)aligned_size;
        h.meta[(uint)nb].alloc_count++;
        return p;
    }
    return null;
}

fn types::ObjHeader* evacuate_object(ImmixHeap* h, types::ObjHeader* obj) {
    if ((obj.flags & types::FLAG_FORWARDED) != 0) {
        return (types::ObjHeader*)obj.fwd_ptr;
    }
    uint osize = types::align16(obj.size);
    types::ObjHeader* dst = alloc_mature_internal(h, osize);
    if (dst == null) {
        return obj;
    }
    immix_copy_bytes(dst, obj, osize);
    dst.flags &= (char)(~(types::FLAG_NURSERY | types::FLAG_FORWARDED | types::FLAG_IN_REMSET));
    dst.epoch = h.mark_epoch;
    dst.fwd_ptr = 0;
    mark_object_lines(h, dst);

    obj.flags |= types::FLAG_FORWARDED;
    obj.fwd_ptr = (uptr)dst;
    h.objects_evacuated++;
    return dst;
}

fn void visit_slot_minor(void* ctx, types::ObjHeader** slot) {
    ImmixHeap* h = (ImmixHeap*)ctx;
    types::ObjHeader* obj = *slot;
    if (obj == null) return;
    if (!is_nursery_obj(h, obj)) return;

    if ((obj.flags & types::FLAG_FORWARDED) != 0) {
        *slot = (types::ObjHeader*)obj.fwd_ptr;
        return;
    }
    types::ObjHeader* promoted = evacuate_object(h, obj);
    *slot = promoted;
    remset::worklist_push(&h.worklist, promoted);
}

fn void visit_slot_major(void* ctx, types::ObjHeader** slot) {
    ImmixHeap* h = (ImmixHeap*)ctx;
    types::ObjHeader* obj = *slot;
    if (obj == null) return;

    if ((obj.flags & types::FLAG_FORWARDED) != 0) {
        *slot = (types::ObjHeader*)obj.fwd_ptr;
        return;
    }

    int blk = block_index_of(h, obj);
    if (blk >= 0 && h.evac_mode && h.meta[(uint)blk].state == types::BLK_EVAC_CANDIDATE) {
        types::ObjHeader* moved = evacuate_object(h, obj);
        *slot = moved;
        remset::worklist_push(&h.worklist, moved);
        return;
    }

    if (obj.epoch == h.mark_epoch) {
        return;
    }
    obj.epoch = h.mark_epoch;
    obj.flags &= (char)(~types::FLAG_NURSERY);
    mark_object_lines(h, obj);
    remset::worklist_push(&h.worklist, obj);
}

fn void run_trace_worklist(ImmixHeap* h, types::TraceSlotFn visitor) {
    while (h.worklist.count > 0) {
        types::ObjHeader* cur = remset::worklist_pop(&h.worklist);
        ushort tag = cur.type_tag;
        if (tag < types::MAX_TYPE_DESCS) {
            types::TraceObjFn tfn = h.types_tbl[tag].trace_fn;
            if (tfn != null) {
                tfn(h, cur, visitor);
            }
        }
    }
}

fn void gc_minor(ImmixHeap* h) {
    h.minor_gcs++;
    remset::worklist_reset(&h.worklist);

    for (uint i = 0; i < h.roots.count; i++) {
        visit_slot_minor(h, h.roots.slots[i]);
    }
    for (uint i = 0; i < h.remset.count; i++) {
        types::ObjHeader* p = h.remset.parents[i];
        if ((p.flags & types::FLAG_FORWARDED) != 0) {
            p = (types::ObjHeader*)p.fwd_ptr;
        }
        ushort tag = p.type_tag;
        if (tag < types::MAX_TYPE_DESCS && h.types_tbl[tag].trace_fn != null) {
            h.types_tbl[tag].trace_fn(h, p, &visit_slot_minor);
        }
    }
    run_trace_worklist(h, &visit_slot_minor);
    remset::remset_clear(&h.remset);

    for (uint b = 0; b < types::MAX_BLOCKS; b++) {
        if (h.meta[b].gen == 0 && h.meta[b].state != types::BLK_FREE) {
            h.meta[b].state = types::BLK_FREE;
            h.meta[b].marked_lines = 0;
            h.meta[b].holes = 1;
            h.meta[b].alloc_count = 0;
            immix_zero_lines(&h.meta[b].line_marks[0], types::LINES_PER_BLK);
        }
    }
    alloc_state_reset(&h.nursery_alloc);
}

fn void gc_major(ImmixHeap* h) {
    h.major_gcs++;
    h.mark_epoch = (char)((((uint)h.mark_epoch) + 1) & 0x7Fu);
    if (h.mark_epoch == 0) h.mark_epoch = 1;

    uint free_blks = count_free_blocks(h);
    h.evac_mode = false;
    if (free_blks <= 16) {
        uint picked = 0;
        for (uint b = 0; b < types::MAX_BLOCKS && picked < 6; b++) {
            if (h.meta[b].state != types::BLK_FREE &&
                h.meta[b].gen == 1 &&
                h.meta[b].holes >= 2 &&
                h.meta[b].marked_lines > 0 &&
                h.meta[b].marked_lines <= 180 &&
                (int)b != h.mature_alloc.cur_block) {
                h.meta[b].state = types::BLK_EVAC_CANDIDATE;
                picked++;
            }
        }
        if (picked > 0) {
            h.evac_mode = true;
            h.evacuations++;
        }
    }

    // Clear line marks across all non-evacuation-candidate blocks
    for (uint b = 0; b < types::MAX_BLOCKS; b++) {
        if (h.meta[b].state != types::BLK_FREE && h.meta[b].state != types::BLK_EVAC_CANDIDATE) {
            immix_zero_lines(&h.meta[b].line_marks[0], types::LINES_PER_BLK);
        }
    }

    remset::worklist_reset(&h.worklist);
    for (uint i = 0; i < h.roots.count; i++) {
        visit_slot_major(h, h.roots.slots[i]);
    }
    run_trace_worklist(h, &visit_slot_major);
    remset::remset_clear(&h.remset);

    // Sweep phase: summarize marked lines & holes via SIMD128, reclaim empty & evacuated blocks
    for (uint b = 0; b < types::MAX_BLOCKS; b++) {
        if (h.meta[b].state == types::BLK_FREE) continue;
        if (h.meta[b].state == types::BLK_EVAC_CANDIDATE || h.meta[b].gen == 0) {
            h.meta[b].state = types::BLK_FREE;
            h.meta[b].gen = 0;
            h.meta[b].marked_lines = 0;
            h.meta[b].holes = 1;
            h.meta[b].alloc_count = 0;
            immix_zero_lines(&h.meta[b].line_marks[0], types::LINES_PER_BLK);
            continue;
        }
        uint marked = 0;
        uint holes = 0;
        simd_summarize_block_lines(&h.meta[b].line_marks[0], types::LINES_PER_BLK, &marked, &holes);
        h.meta[b].marked_lines = (ushort)marked;
        h.meta[b].holes = (ushort)holes;
        if (marked == 0) {
            h.meta[b].state = types::BLK_FREE;
            h.meta[b].alloc_count = 0;
        } else if (holes == 0) {
            h.meta[b].state = types::BLK_FULL;
        } else {
            h.meta[b].state = types::BLK_RECYCLABLE;
        }
    }
    alloc_state_reset(&h.nursery_alloc);
    alloc_state_reset(&h.mature_alloc);
    h.evac_mode = false;
}

fn types::ObjHeader* gc_alloc(ImmixHeap* h, ushort type_tag, uint raw_size, uint val_id) {
    uint osize = types::align16(raw_size);
    if (osize < 16) osize = 16;

    AllocatorState* al = &h.nursery_alloc;
    if (al.cur_block < 0 || al.cursor + (uptr)osize > al.limit) {
        if (al.cur_block >= 0) {
            if (!alloc_seek_hole_in_block(h, al, al.cur_block, al.hole_end_line, osize)) {
                al.cur_block = -1;
            }
        }
        if (al.cur_block < 0) {
            // Limit nursery to 8 blocks before triggering minor GC
            if (count_nursery_blocks(h) >= 8 || count_free_blocks(h) <= 6) {
                gc_minor(h);
                if (count_free_blocks(h) <= 8) {
                    gc_major(h);
                }
            }
            int nb = acquire_free_block(h, 0);
            if (nb < 0) {
                gc_major(h);
                nb = acquire_free_block(h, 0);
                if (nb < 0) return null;
            }
            if (!alloc_seek_hole_in_block(h, al, nb, 0, osize)) {
                return null;
            }
        }
    }

    types::ObjHeader* obj = (types::ObjHeader*)al.cursor;
    al.cursor += (uptr)osize;
    h.meta[(uint)al.cur_block].alloc_count++;
    obj.size = osize;
    obj.type_tag = type_tag;
    obj.flags = types::FLAG_NURSERY;
    obj.epoch = 0;
    obj.fwd_ptr = 0;
    obj.val_id = val_id;

    h.bytes_allocated += (ulong)osize;
    h.objects_allocated++;
    return obj;
}

fn void gc_write_barrier(ImmixHeap* h, types::ObjHeader* parent, types::ObjHeader** slot, types::ObjHeader* child) {
    *slot = child;
    if (child != null && !is_nursery_obj(h, parent) && is_nursery_obj(h, child)) {
        h.write_barriers_fired++;
        remset::remset_add(&h.remset, parent);
    }
}

fn ulong gc_hash_subgraph(ImmixHeap* h, types::ObjHeader* root, uint depth_limit) {
    if (root == null || depth_limit == 0) return 0x9e3779b97f4a7c15;
    ulong acc = 14695981039346656037;
    ushort tag = root.type_tag;
    if (tag < types::MAX_TYPE_DESCS && h.types_tbl[tag].hash_fn != null) {
        acc ^= h.types_tbl[tag].hash_fn(root);
        acc *= 1099511628211;
    }
    if (tag == types::TY_BINNODE) {
        types::BinNode* n = (types::BinNode*)root;
        acc ^= gc_hash_subgraph(h, n.left, depth_limit - 1) * 0xbf58476d1ce4e5b9;
        acc ^= gc_hash_subgraph(h, n.right, depth_limit - 1) * 0x94d049bb133111eb;
    } else if (tag == types::TY_CLOSURE) {
        types::ClosureEnv* c = (types::ClosureEnv*)root;
        for (uint i = 0; i < c.num_upvals && i < 4; i++) {
            acc ^= gc_hash_subgraph(h, c.upvals[i], depth_limit - 1);
            acc *= 1099511628211;
        }
    }
    return acc;
}
