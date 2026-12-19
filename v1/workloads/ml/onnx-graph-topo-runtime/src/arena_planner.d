module arena_planner;

import graph;

extern(C) @nogc nothrow:

struct IntervalSpan {
    uint start;
    uint end;
}

private void sort_spans(IntervalSpan* spans, uint count) {
    for (uint i = 1; i < count; i++) {
        IntervalSpan key = spans[i];
        int j = cast(int)i - 1;
        while (j >= 0 && spans[j].start > key.start) {
            spans[j + 1] = spans[j];
            j--;
        }
        spans[j + 1] = key;
    }
}

/*
 * Computes liveness intervals [first_use, last_use] across topological steps,
 * then assigns memory-reusing offsets via interval graph coloring (greedy
 * best-fit over active conflicting intervals sorted by tensor byte size).
 */
bool plan_arena_offsets(ComputeGraph* g, uint* out_arena_bytes, uint* out_naive_bytes) {
    for (uint t = 0; t < g.num_tensors; t++) {
        g.tensors[t].first_use = -1;
        g.tensors[t].last_use = -1;
        g.tensors[t].arena_offset = 0;
        g.tensors[t].naive_offset = 0;
    }

    for (uint step = 0; step < g.topo_len; step++) {
        OpNode* op = &g.ops[g.topo_order[step]];
        int out_id = op.output;
        if (out_id >= 0) {
            TensorDesc* td = &g.tensors[out_id];
            if (td.first_use < 0) td.first_use = cast(int)step;
            if (cast(int)step > td.last_use) td.last_use = cast(int)step;
        }
        for (uint k = 0; k < op.num_inputs; k++) {
            int in_id = op.inputs[k];
            if (in_id >= 0) {
                TensorDesc* td = &g.tensors[in_id];
                if (td.first_use < 0) td.first_use = 0;
                if (cast(int)step > td.last_use) td.last_use = cast(int)step;
            }
        }
    }

    /* Pin inputs across [0, topo_len] and outputs through topo_len so they are never clobbered */
    for (uint t = 0; t < g.num_tensors; t++) {
        TensorDesc* td = &g.tensors[t];
        if (td.is_weight) continue;
        if (td.is_input) {
            td.first_use = 0;
            td.last_use = cast(int)g.topo_len;
        } else if (td.is_output) {
            td.last_use = cast(int)g.topo_len;
        }
    }

    /* Collect non-weight tensors and assign naive sequential offsets */
    uint[MAX_TENSORS] active_ids;
    uint num_active = 0;
    uint naive_cursor = 0;
    for (uint t = 0; t < g.num_tensors; t++) {
        TensorDesc* td = &g.tensors[t];
        if (td.is_weight || td.first_use < 0) continue;
        td.naive_offset = naive_cursor;
        naive_cursor += td.byte_size;
        active_ids[num_active++] = t;
    }

    /* Sort by byte_size descending, then first_use ascending (greedy interval coloring) */
    for (uint i = 1; i < num_active; i++) {
        uint key_id = active_ids[i];
        int j = cast(int)i - 1;
        while (j >= 0) {
            TensorDesc* tj = &g.tensors[active_ids[j]];
            TensorDesc* tk = &g.tensors[key_id];
            bool swap = (tj.byte_size < tk.byte_size) ||
                        (tj.byte_size == tk.byte_size && tj.first_use > tk.first_use);
            if (!swap) break;
            active_ids[j + 1] = active_ids[j];
            j--;
        }
        active_ids[j + 1] = key_id;
    }

    bool[MAX_TENSORS] placed;
    for (uint i = 0; i < MAX_TENSORS; i++) placed[i] = false;

    uint peak_arena = 0;
    IntervalSpan[MAX_TENSORS] conflicts;

    for (uint idx = 0; idx < num_active; idx++) {
        uint tid = active_ids[idx];
        TensorDesc* cur = &g.tensors[tid];

        uint c_count = 0;
        for (uint prev = 0; prev < idx; prev++) {
            uint pid = active_ids[prev];
            if (!placed[pid]) continue;
            TensorDesc* other = &g.tensors[pid];
            bool overlaps = !(other.last_use < cur.first_use || cur.last_use < other.first_use);
            if (overlaps) {
                conflicts[c_count].start = other.arena_offset;
                conflicts[c_count].end = other.arena_offset + other.byte_size;
                c_count++;
            }
        }

        sort_spans(&conflicts[0], c_count);

        uint cand = 0;
        for (uint i = 0; i < c_count; i++) {
            if (cand + cur.byte_size <= conflicts[i].start) {
                break;
            }
            if (conflicts[i].end > cand) {
                cand = (conflicts[i].end + 15u) & ~15u;
            }
        }

        cur.arena_offset = cand;
        placed[tid] = true;
        if (cand + cur.byte_size > peak_arena) {
            peak_arena = cand + cur.byte_size;
        }
    }

    *out_arena_bytes = peak_arena;
    *out_naive_bytes = naive_cursor;
    return true;
}

bool verify_arena_plan(const ComputeGraph* g) {
    for (uint i = 0; i < g.num_tensors; i++) {
        const TensorDesc* a = &g.tensors[i];
        if (a.is_weight || a.first_use < 0) continue;
        for (uint j = i + 1; j < g.num_tensors; j++) {
            const TensorDesc* b = &g.tensors[j];
            if (b.is_weight || b.first_use < 0) continue;
            bool time_overlap = !(a.last_use < b.first_use || b.last_use < a.first_use);
            if (time_overlap) {
                uint a_end = a.arena_offset + a.byte_size;
                uint b_end = b.arena_offset + b.byte_size;
                bool mem_overlap = !(a_end <= b.arena_offset || b_end <= a.arena_offset);
                if (mem_overlap) return false;
            }
        }
    }
    return true;
}
