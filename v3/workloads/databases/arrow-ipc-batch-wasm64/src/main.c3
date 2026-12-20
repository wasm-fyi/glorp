module main;

import mem;
import ipc;
import arrow_ops;

const usz ARENA_BYTES = 262144;
const usz SCRATCH_BYTES = 65536;
const usz ROWS_PER_BATCH = 512;

char[ARENA_BYTES] g_ipc_arena @align(64);
char[SCRATCH_BYTES] g_body_scratch @align(64);

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn void set_valid_bit(char* bitmap, usz row, bool valid) @inline {
    if (valid) {
        bitmap[row >> 3] |= (char)(1 << (row & 7));
    } else {
        bitmap[row >> 3] &= (char)(~(1 << (row & 7)));
    }
}

fn void write_dictionary_batch(
    ipc::IpcStreamWriter* w,
    char** entries,
    int count,
    uint is_delta
) {
    mem::memset(&g_body_scratch[0], 0, 1024);
    int* offs = (int*)&g_body_scratch[0];
    usz off_bytes = ipc::align_up((usz)(count + 1) * 4, ipc::ARROW_ALIGN);
    char* str_buf = &g_body_scratch[off_bytes];

    int cursor = 0;
    offs[0] = 0;
    for (int i = 0; i < count; i++) {
        char* s = entries[i];
        int slen = 0;
        while (s[slen] != 0) {
            str_buf[cursor + slen] = s[slen];
            slen++;
        }
        cursor += slen;
        offs[i + 1] = cursor;
    }

    ipc::IpcMessageHeader hdr;
    mem::memset(&hdr, 0, ipc::IpcMessageHeader::size);
    hdr.kind = ipc::MSG_DICTIONARY_BATCH;
    hdr.dict_id = 100;
    hdr.is_delta = is_delta;
    hdr.num_nodes = 1;
    hdr.num_buffers = 2;
    hdr.nodes[0].length = (ulong)count;
    hdr.buffers[0].offset = 0;
    hdr.buffers[0].length = (ulong)((count + 1) * 4);
    hdr.buffers[1].offset = (ulong)off_bytes;
    hdr.buffers[1].length = (ulong)cursor;

    ipc::ipc_write_message(w, &hdr, &g_body_scratch[0], off_bytes + (usz)cursor);
}

fn void write_record_batch(
    ipc::IpcStreamWriter* w,
    ulong* rng,
    usz batch_idx,
    int dict_count
) {
    usz n = ROWS_PER_BATCH;
    usz bmp_bytes = ipc::align_up((n + 7) >> 3, ipc::ARROW_ALIGN); // 64 bytes for 512 rows

    usz off_c0_valid = 0;
    usz off_c0_vals  = off_c0_valid + bmp_bytes;
    usz off_c1_valid = off_c0_vals + ipc::align_up(n * 8, ipc::ARROW_ALIGN);
    usz off_c1_idx   = off_c1_valid + bmp_bytes;
    usz off_c2_valid = off_c1_idx + ipc::align_up(n * 4, ipc::ARROW_ALIGN);
    usz off_c2_vals  = off_c2_valid + bmp_bytes;
    usz off_c3_valid = off_c2_vals + ipc::align_up(n * 8, ipc::ARROW_ALIGN);
    usz off_c3_offs  = off_c3_valid + bmp_bytes;
    usz off_c3_data  = off_c3_offs + ipc::align_up((n + 1) * 4, ipc::ARROW_ALIGN);

    mem::memset(&g_body_scratch[0], 0, off_c3_data);

    char* c0_valid = &g_body_scratch[off_c0_valid];
    long* c0_vals  = (long*)&g_body_scratch[off_c0_vals];
    char* c1_valid = &g_body_scratch[off_c1_valid];
    int*  c1_idx   = (int*)&g_body_scratch[off_c1_idx];
    char* c2_valid = &g_body_scratch[off_c2_valid];
    double* c2_vals = (double*)&g_body_scratch[off_c2_vals];
    char* c3_valid = &g_body_scratch[off_c3_valid];
    int*  c3_offs  = (int*)&g_body_scratch[off_c3_offs];
    char* c3_data  = &g_body_scratch[off_c3_data];

    ulong n0 = 0;
    ulong n1 = 0;
    ulong n2 = 0;
    ulong n3 = 0;
    int str_pos = 0;
    c3_offs[0] = 0;

    for (usz r = 0; r < n; r++) {
        ulong z = splitmix64(rng);

        bool v0 = (z & 15) != 0;
        set_valid_bit(c0_valid, r, v0);
        if (!v0) n0++;
        c0_vals[r] = (long)(batch_idx * 1000 + r * 3) ^ (long)(z & 0xffff);

        bool v1 = ((z >> 4) & 7) != 0;
        set_valid_bit(c1_valid, r, v1);
        if (!v1) n1++;
        c1_idx[r] = (int)((z >> 8) % (ulong)dict_count);

        bool v2 = ((z >> 16) & 15) != 0;
        set_valid_bit(c2_valid, r, v2);
        if (!v2) n2++;
        int raw_val = (int)((z >> 20) & 0xfff) - 512;
        c2_vals[r] = (double)raw_val * 0.375;

        bool v3 = ((z >> 32) & 7) != 0;
        set_valid_bit(c3_valid, r, v3);
        if (!v3) n3++;
        int slen = 6 + (int)((z >> 36) & 15);
        for (int k = 0; k < slen; k++) {
            if (k == 4 && ((z >> 40) & 1) == 0) {
                c3_data[str_pos + k] = ':';
            } else {
                c3_data[str_pos + k] = (char)('a' + ((int)((z >> (k & 7)) + (ulong)k) % 26));
            }
        }
        str_pos += slen;
        c3_offs[r + 1] = str_pos;
    }

    ipc::IpcMessageHeader hdr;
    mem::memset(&hdr, 0, ipc::IpcMessageHeader::size);
    hdr.kind = ipc::MSG_RECORD_BATCH;
    hdr.num_nodes = 4;
    hdr.num_buffers = 9;

    hdr.nodes[0].length = (ulong)n; hdr.nodes[0].null_count = n0;
    hdr.nodes[1].length = (ulong)n; hdr.nodes[1].null_count = n1;
    hdr.nodes[2].length = (ulong)n; hdr.nodes[2].null_count = n2;
    hdr.nodes[3].length = (ulong)n; hdr.nodes[3].null_count = n3;

    hdr.buffers[0] = { (ulong)off_c0_valid, (ulong)bmp_bytes };
    hdr.buffers[1] = { (ulong)off_c0_vals,  (ulong)(n * 8) };
    hdr.buffers[2] = { (ulong)off_c1_valid, (ulong)bmp_bytes };
    hdr.buffers[3] = { (ulong)off_c1_idx,   (ulong)(n * 4) };
    hdr.buffers[4] = { (ulong)off_c2_valid, (ulong)bmp_bytes };
    hdr.buffers[5] = { (ulong)off_c2_vals,  (ulong)(n * 8) };
    hdr.buffers[6] = { (ulong)off_c3_valid, (ulong)bmp_bytes };
    hdr.buffers[7] = { (ulong)off_c3_offs,  (ulong)((n + 1) * 4) };
    hdr.buffers[8] = { (ulong)off_c3_data,  (ulong)str_pos };

    ipc::ipc_write_message(w, &hdr, &g_body_scratch[0], off_c3_data + (usz)str_pos);
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;
    ulong rng = 0xa440a19c0001;

    ipc::IpcStreamWriter writer;
    writer.base = &g_ipc_arena[0];
    writer.cap = ARENA_BYTES;
    writer.pos = 0;

    // 1. Write Schema message
    ipc::IpcMessageHeader schema_hdr;
    mem::memset(&schema_hdr, 0, ipc::IpcMessageHeader::size);
    schema_hdr.kind = ipc::MSG_SCHEMA;
    schema_hdr.num_nodes = 4;
    ipc::ipc_write_message(&writer, &schema_hdr, null, 0);

    // 2. Write initial DictionaryBatch (8 region codes)
    char*[8] dict0 = { "EU-WEST", "EU-EAST", "US-EAST", "US-WEST", "AP-SOUTH", "AP-EAST", "SA-EAST", "AF-NORTH" };
    write_dictionary_batch(&writer, &dict0[0], 8, 0);

    // 3. Write 3 RecordBatches (1536 rows)
    for (usz b = 0; b < 3; b++) {
        write_record_batch(&writer, &rng, b, 8);
    }

    // 4. Write delta DictionaryBatch (+4 region codes) + 2 more RecordBatches (1024 rows)
    char*[4] dict1 = { "EU-NORTH", "US-CENTRAL", "ME-WEST", "OC-EAST" };
    write_dictionary_batch(&writer, &dict1[0], 4, 1);
    for (usz b = 3; b < 5; b++) {
        write_record_batch(&writer, &rng, b, 12);
    }
    ipc::ipc_write_eos(&writer);

    // Zero-copy stream decode and SIMD128 analytical evaluation
    ipc::IpcStreamReader reader;
    reader.base = &g_ipc_arena[0];
    reader.len = writer.pos;
    reader.pos = 0;

    ipc::DictStore dict_store;
    mem::memset(&dict_store, 0, ipc::DictStore::size);

    long[32] group_sums;
    mem::memset(&group_sums[0], 0, 32 * 8);

    uint kind = 0;
    ipc::IpcMessageHeader hdr;
    char* body = null;
    usz batch_num = 0;

    arrow_ops::RowPredicate[2] preds = {
        &arrow_ops::pred_region_eu_or_us,
        &arrow_ops::pred_utf8_has_sep
    };

    while (ipc::ipc_read_next(&reader, &kind, &hdr, &body)) {
        h = fnv1a_u64(h, (ulong)kind);
        if (kind == ipc::MSG_DICTIONARY_BATCH) {
            ipc::apply_dictionary_batch(&dict_store, &hdr, body);
            h = fnv1a_u64(h, (ulong)dict_store.count);
        } else if (kind == ipc::MSG_RECORD_BATCH) {
            ipc::RecordBatchView view = ipc::decode_record_batch_zero_copy(&hdr, body);
            usz nr = (usz)view.num_rows;

            // Verify SIMD128 validity bitmap popcounts match metadata null_count across all 4 columns
            uint v0 = arrow_ops::count_valid_bits_simd(view.col0_valid, nr);
            uint v1 = arrow_ops::count_valid_bits_simd(view.col1_valid, nr);
            uint v2 = arrow_ops::count_valid_bits_simd(view.col2_valid, nr);
            uint v3 = arrow_ops::count_valid_bits_simd(view.col3_valid, nr);
            if ((ulong)(nr - v0) != view.col0_nulls ||
                (ulong)(nr - v1) != view.col1_nulls ||
                (ulong)(nr - v2) != view.col2_nulls ||
                (ulong)(nr - v3) != view.col3_nulls) {
                return 0xDEAD0001;
            }

            arrow_ops::RowPredicate p = preds[batch_num & 1];
            arrow_ops::QueryAgg agg = arrow_ops::evaluate_batch(&view, &dict_store, p, &group_sums);
            h = fnv1a_u64(h, (ulong)agg.total_cents);
            h = fnv1a_u64(h, (ulong)agg.min_id);
            h = fnv1a_u64(h, (ulong)agg.max_id);
            h = fnv1a_u64(h, (ulong)agg.matched_rows);
            h = fnv1a_u64(h, (ulong)agg.valid_rows);
            batch_num++;
        }
    }

    for (int g = 0; g < dict_store.count; g++) {
        h = fnv1a_u64(h, (ulong)group_sums[g]);
    }
    h = fnv1a_u64(h, (ulong)batch_num);
    return h;
}
