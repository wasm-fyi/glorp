const SPARSE_N: usize = 256;
const BIT_WORDS: usize = 128;

var sparse_a: [SPARSE_N]u16 = undefined;
var sparse_b: [SPARSE_N]u16 = undefined;
var sparse_out: [SPARSE_N * 2]u16 = undefined;
var dense_a: [BIT_WORDS]u32 = undefined;
var dense_b: [BIT_WORDS]u32 = undefined;
var dense_out: [BIT_WORDS]u32 = undefined;

fn popcount32(x_in: u32) u32 {
    var x = x_in;
    x = x -% ((x >> 1) & 0x55555555);
    x = (x & 0x33333333) +% ((x >> 2) & 0x33333333);
    return (((x +% (x >> 4)) & 0x0f0f0f0f) *% 0x01010101) >> 24;
}

export fn benchmark() u32 {
    var seed: u32 = 0x77771111;
    var va: u16 = 5;
    var vb: u16 = 3;
    var i: usize = 0;
    while (i < SPARSE_N) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        va +%= @truncate(1 +% ((seed >> 24) & 15));
        vb +%= @truncate(1 +% ((seed >> 20) & 15));
        sparse_a[i] = va;
        sparse_b[i] = vb;
    }

    // Sorted 16-bit container union
    var ia: usize = 0;
    var ib: usize = 0;
    var ulen: usize = 0;
    var inter_cnt: u32 = 0;
    while (ia < SPARSE_N and ib < SPARSE_N) {
        const a = sparse_a[ia];
        const b = sparse_b[ib];
        if (a < b) {
            sparse_out[ulen] = a;
            ulen += 1;
            ia += 1;
        } else if (b < a) {
            sparse_out[ulen] = b;
            ulen += 1;
            ib += 1;
        } else {
            sparse_out[ulen] = a;
            ulen += 1;
            inter_cnt +%= 1;
            ia += 1;
            ib += 1;
        }
    }
    while (ia < SPARSE_N) : (ia += 1) {
        sparse_out[ulen] = sparse_a[ia];
        ulen += 1;
    }
    while (ib < SPARSE_N) : (ib += 1) {
        sparse_out[ulen] = sparse_b[ib];
        ulen += 1;
    }

    // Populate dense bitmap chunks and combine
    i = 0;
    while (i < BIT_WORDS) : (i += 1) {
        seed = seed *% 1664525 +% 1013904223;
        dense_a[i] = seed;
        seed = seed *% 1664525 +% 1013904223;
        dense_b[i] = seed;
    }
    @memcpy(&dense_out, &dense_a);

    var acc: u32 = 2166136261 ^ inter_cnt;
    i = 0;
    while (i < BIT_WORDS) : (i += 1) {
        const u_word = dense_out[i] | dense_b[i];
        const i_word = dense_out[i] & dense_b[i];
        dense_out[i] = u_word;
        acc = (acc ^ popcount32(u_word) ^ (popcount32(i_word) << 8)) *% 16777619;
    }
    i = 0;
    while (i < ulen) : (i += 1) {
        acc = (acc ^ @as(u32, sparse_out[i])) *% 16777619;
    }
    return acc;
}
