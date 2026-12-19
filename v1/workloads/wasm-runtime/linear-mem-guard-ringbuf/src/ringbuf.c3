module ringbuf;

import mem;

const uint RING_CAP = 131072; // 128 KiB = 2 Wasm pages (power of 2)
const uint RING_MASK = RING_CAP - 1;
const uint WASM_PAGE_SIZE = 65536;

struct RingBuf {
    char[RING_CAP] data;
    uint head; // write cursor (monotonic)
    uint tail; // read cursor (monotonic)
}

fn void init(RingBuf* rb) {
    rb.head = 0;
    rb.tail = 0;
}

fn uint available(RingBuf* rb) {
    return rb.head - rb.tail;
}

fn uint free_space(RingBuf* rb) {
    return RING_CAP - (rb.head - rb.tail);
}

// Returns an index inside rb.data that lies on an exact 64KB Wasm page boundary.
fn uint find_page_boundary_idx(RingBuf* rb) {
    usz addr = (usz)&rb.data[0];
    uint rem = (uint)(addr & (WASM_PAGE_SIZE - 1));
    return (WASM_PAGE_SIZE - rem) & (WASM_PAGE_SIZE - 1);
}

fn bool write_bytes(RingBuf* rb, char* src, uint len) {
    if (len > free_space(rb)) return false;
    uint pos = rb.head & RING_MASK;
    uint first = RING_CAP - pos;
    if (first >= len) {
        mem::memcpy(&rb.data[pos], src, (usz)len);
    } else {
        mem::memcpy(&rb.data[pos], src, (usz)first);
        mem::memcpy(&rb.data[0], &src[first], (usz)(len - first));
    }
    rb.head += len;
    return true;
}

fn bool peek_bytes_at(RingBuf* rb, uint rel_off, char* dst, uint len) {
    if (rel_off + len > available(rb)) return false;
    uint pos = (rb.tail + rel_off) & RING_MASK;
    uint first = RING_CAP - pos;
    if (first >= len) {
        mem::memcpy(dst, &rb.data[pos], (usz)len);
    } else {
        mem::memcpy(dst, &rb.data[pos], (usz)first);
        mem::memcpy(&dst[first], &rb.data[0], (usz)(len - first));
    }
    return true;
}

fn bool read_bytes(RingBuf* rb, char* dst, uint len) {
    if (!peek_bytes_at(rb, 0, dst, len)) return false;
    rb.tail += len;
    return true;
}

fn bool write_u16_le(RingBuf* rb, ushort v) {
    char[2] tmp;
    tmp[0] = (char)(v & 0xFF);
    tmp[1] = (char)((v >> 8) & 0xFF);
    return write_bytes(rb, &tmp[0], 2);
}

fn bool write_u32_le(RingBuf* rb, uint v) {
    if (free_space(rb) < 4) return false;
    uint pos = rb.head & RING_MASK;
    if (pos <= RING_CAP - 4) {
        // Direct unaligned multi-byte store across internal 64KB page boundaries
        char* p = &rb.data[pos];
        p[0] = (char)(v & 0xFF);
        p[1] = (char)((v >> 8) & 0xFF);
        p[2] = (char)((v >> 16) & 0xFF);
        p[3] = (char)((v >> 24) & 0xFF);
        rb.head += 4;
        return true;
    }
    char[4] tmp;
    tmp[0] = (char)(v & 0xFF);
    tmp[1] = (char)((v >> 8) & 0xFF);
    tmp[2] = (char)((v >> 16) & 0xFF);
    tmp[3] = (char)((v >> 24) & 0xFF);
    return write_bytes(rb, &tmp[0], 4);
}

fn bool write_u64_be(RingBuf* rb, ulong v) {
    char[8] tmp;
    for (uint i = 0; i < 8; i++) {
        tmp[i] = (char)((v >> ((7 - i) * 8)) & 0xFF);
    }
    return write_bytes(rb, &tmp[0], 8);
}

fn bool read_u16_le(RingBuf* rb, ushort* out) {
    char[2] tmp;
    if (!read_bytes(rb, &tmp[0], 2)) return false;
    *out = ((ushort)tmp[0]) | (((ushort)tmp[1]) << 8);
    return true;
}

fn bool read_u32_le(RingBuf* rb, uint* out) {
    char[4] tmp;
    if (!read_bytes(rb, &tmp[0], 4)) return false;
    *out = ((uint)tmp[0]) | (((uint)tmp[1]) << 8) | (((uint)tmp[2]) << 16) | (((uint)tmp[3]) << 24);
    return true;
}

fn bool read_u64_be(RingBuf* rb, ulong* out) {
    char[8] tmp;
    if (!read_bytes(rb, &tmp[0], 8)) return false;
    ulong acc = 0;
    for (uint i = 0; i < 8; i++) {
        acc = (acc << 8) | (ulong)tmp[i];
    }
    *out = acc;
    return true;
}
