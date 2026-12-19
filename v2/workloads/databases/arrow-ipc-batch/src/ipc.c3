module ipc;

import mem;

const uint IPC_CONTINUATION = 0xFFFFFFFF;
const uint IPC_MAGIC_META   = 0x4152524F; // 'ARRO'
const usz  ARROW_ALIGN      = 64;

const uint MSG_SCHEMA           = 1;
const uint MSG_DICTIONARY_BATCH = 2;
const uint MSG_RECORD_BATCH     = 3;

struct FieldNode {
    ulong length;
    ulong null_count;
}

struct BufferDesc {
    ulong offset;
    ulong length;
}

// Encapsulated Arrow IPC metadata header (8-byte aligned)
struct IpcMessageHeader {
    uint magic;
    uint kind;       // MsgKind
    uint num_nodes;
    uint num_buffers;
    uint dict_id;
    uint is_delta;
    ulong body_length;
    FieldNode[4] nodes;
    BufferDesc[10] buffers;
}

// Zero-copy view into a parsed RecordBatch or DictionaryBatch body
struct RecordBatchView {
    ulong num_rows;
    // Column 0: Int64 (buffer 0 = validity, buffer 1 = values)
    char* col0_valid;
    ulong col0_nulls;
    long* col0_vals;
    // Column 1: Dictionary(Int32 -> Utf8) (buffer 2 = validity, buffer 3 = indices)
    char* col1_valid;
    ulong col1_nulls;
    int*  col1_idx;
    // Column 2: Float64 (buffer 4 = validity, buffer 5 = values)
    char* col2_valid;
    ulong col2_nulls;
    double* col2_vals;
    // Column 3: Utf8 (buffer 6 = validity, buffer 7 = int32 offsets, buffer 8 = utf8 bytes)
    char* col3_valid;
    ulong col3_nulls;
    int*  col3_offsets;
    char* col3_bytes;
    usz   col3_bytes_len;
}

struct DictStore {
    int count;
    int[32] offsets; // offsets[0..count] into bytes
    char[512] bytes;
    int bytes_used;
}

struct IpcStreamWriter {
    char* base;
    usz cap;
    usz pos;
}

fn usz align_up(usz v, usz align) @inline {
    return (v + align - 1) & ~(align - 1);
}

fn void write_u32(char* p, uint v) @inline {
    p[0] = (char)(v & 0xff);
    p[1] = (char)((v >> 8) & 0xff);
    p[2] = (char)((v >> 16) & 0xff);
    p[3] = (char)((v >> 24) & 0xff);
}

fn uint read_u32(char* p) @inline {
    return (uint)p[0] | ((uint)p[1] << 8) | ((uint)p[2] << 16) | ((uint)p[3] << 24);
}

fn usz ipc_write_message(
    IpcStreamWriter* w,
    IpcMessageHeader* hdr,
    char* body_src,
    usz body_len
) {
    usz meta_size = align_up(IpcMessageHeader::size, 8);
    usz aligned_body = align_up(body_len, ARROW_ALIGN);
    hdr.magic = IPC_MAGIC_META;
    hdr.body_length = (ulong)aligned_body;

    // 8-byte continuation + metadata_size framing
    write_u32(w.base + w.pos, IPC_CONTINUATION);
    write_u32(w.base + w.pos + 4, (uint)meta_size);
    w.pos += 8;

    mem::memset(w.base + w.pos, 0, meta_size);
    mem::memcpy(w.base + w.pos, hdr, IpcMessageHeader::size);
    w.pos += meta_size;

    // Align body start to 64 bytes for SIMD128 zero-copy scans
    usz body_pad = align_up(w.pos, ARROW_ALIGN) - w.pos;
    if (body_pad > 0) {
        // Store pad notice? No: in our framing, body starts immediately after metadata
        // Wait: ensure header+8 is already 64B aligned? Actually let's record exact body offset or pad metadata_size to 64B!
    }
    // Pad metadata block up to 64-byte boundary so zero-copy body buffers are naturally 64B-aligned!
    usz pre_meta = w.pos - meta_size;
    usz total_to_align = align_up(w.pos, ARROW_ALIGN);
    if (total_to_align > w.pos) {
        usz extra = total_to_align - w.pos;
        mem::memset(w.base + w.pos, 0, extra);
        write_u32(w.base + pre_meta - 4, (uint)(meta_size + extra));
        w.pos = total_to_align;
    }

    if (body_len > 0 && body_src != null) {
        mem::memcpy(w.base + w.pos, body_src, body_len);
    }
    if (aligned_body > body_len) {
        mem::memset(w.base + w.pos + body_len, 0, aligned_body - body_len);
    }
    w.pos += aligned_body;
    return w.pos;
}

fn void ipc_write_eos(IpcStreamWriter* w) {
    write_u32(w.base + w.pos, IPC_CONTINUATION);
    write_u32(w.base + w.pos + 4, 0);
    w.pos += 8;
}

struct IpcStreamReader {
    char* base;
    usz len;
    usz pos;
}

// Reads next IPC message returning (ok, kind, hdr_ptr, body_ptr)
fn bool ipc_read_next(
    IpcStreamReader* r,
    uint* out_kind,
    IpcMessageHeader* out_hdr,
    char** out_body
) {
    if (r.pos + 8 > r.len) return false;
    uint cont = read_u32(r.base + r.pos);
    uint meta_len = read_u32(r.base + r.pos + 4);
    r.pos += 8;

    if (cont != IPC_CONTINUATION || meta_len == 0) {
        return false; // EOS or malformed
    }
    if (r.pos + (usz)meta_len > r.len) return false;
    mem::memcpy(out_hdr, r.base + r.pos, IpcMessageHeader::size);
    r.pos += (usz)meta_len;

    if (out_hdr.magic != IPC_MAGIC_META) return false;
    usz body_len = (usz)out_hdr.body_length;
    if (r.pos + body_len > r.len) return false;

    *out_kind = out_hdr.kind;
    *out_body = r.base + r.pos;
    r.pos += body_len;
    return true;
}

fn RecordBatchView decode_record_batch_zero_copy(IpcMessageHeader* hdr, char* body) {
    RecordBatchView v;
    v.num_rows = hdr.nodes[0].length;

    v.col0_nulls = hdr.nodes[0].null_count;
    v.col0_valid = body + (usz)hdr.buffers[0].offset;
    v.col0_vals  = (long*)(body + (usz)hdr.buffers[1].offset);

    v.col1_nulls = hdr.nodes[1].null_count;
    v.col1_valid = body + (usz)hdr.buffers[2].offset;
    v.col1_idx   = (int*)(body + (usz)hdr.buffers[3].offset);

    v.col2_nulls = hdr.nodes[2].null_count;
    v.col2_valid = body + (usz)hdr.buffers[4].offset;
    v.col2_vals  = (double*)(body + (usz)hdr.buffers[5].offset);

    v.col3_nulls     = hdr.nodes[3].null_count;
    v.col3_valid     = body + (usz)hdr.buffers[6].offset;
    v.col3_offsets   = (int*)(body + (usz)hdr.buffers[7].offset);
    v.col3_bytes     = body + (usz)hdr.buffers[8].offset;
    v.col3_bytes_len = (usz)hdr.buffers[8].length;
    return v;
}

fn void apply_dictionary_batch(DictStore* store, IpcMessageHeader* hdr, char* body) {
    if (hdr.is_delta == 0) {
        store.count = 0;
        store.bytes_used = 0;
        store.offsets[0] = 0;
    }
    int n_entries = (int)hdr.nodes[0].length;
    int* offs = (int*)(body + (usz)hdr.buffers[0].offset);
    char* data = body + (usz)hdr.buffers[1].offset;
    int base_off = store.bytes_used;

    for (int i = 0; i < n_entries; i++) {
        if (store.count >= 31) break;
        int s = offs[i];
        int e = offs[i + 1];
        int slen = e - s;
        if (store.bytes_used + slen > 512) break;
        mem::memcpy(&store.bytes[store.bytes_used], data + s, (usz)slen);
        store.bytes_used += slen;
        store.count++;
        store.offsets[store.count] = base_off + e;
    }
}
