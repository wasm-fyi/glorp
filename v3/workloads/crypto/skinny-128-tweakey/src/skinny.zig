const std = @import("std");

extern "tweakey" fn tk_mem_reset() void;
extern "tweakey" fn tk_upload_tables(sbox_ptr: u64, inv_ptr: u64, rc_ptr: u64) void;
extern "tweakey" fn tk_store_schedule(slot: u32, rk_ptr: u64) void;
extern "tweakey" fn tk_sub_bytes_mem(state_ptr: u64, inv: u32) void;
extern "tweakey" fn tk_add_round_tweakey(state_ptr: u64, slot: u32, round: u32) void;
extern "tweakey" fn tk_bank_digest() u64;

pub const ROUNDS: usize = 40;

pub const SBOX_8: [256]u8 = blk: {
    @setEvalBranchQuota(50000);
    var tbl: [256]u8 = undefined;
    for (0..256) |idx| {
        var x: u8 = @intCast(idx);
        for (0..4) |r| {
            x ^= (~((x >> 2) | (x >> 3))) & 0x11;
            const b0 = (x >> 0) & 1;
            const b1 = (x >> 1) & 1;
            const b2 = (x >> 2) & 1;
            const b3 = (x >> 3) & 1;
            const b4 = (x >> 4) & 1;
            const b5 = (x >> 5) & 1;
            const b6 = (x >> 6) & 1;
            const b7 = (x >> 7) & 1;
            if (r < 3) {
                x = (b2 << 7) | (b1 << 6) | (b7 << 5) | (b6 << 4) | (b4 << 3) | (b0 << 2) | (b3 << 1) | b5;
            } else {
                x = (b7 << 7) | (b6 << 6) | (b5 << 5) | (b4 << 4) | (b3 << 3) | (b1 << 2) | (b2 << 1) | b0;
            }
        }
        tbl[idx] = x;
    }
    break :blk tbl;
};

pub const INV_SBOX_8: [256]u8 = blk: {
    var inv: [256]u8 = undefined;
    for (0..256) |idx| {
        inv[SBOX_8[idx]] = @intCast(idx);
    }
    break :blk inv;
};

pub const ROUND_CONSTANTS: [ROUNDS]u8 = blk: {
    var rc_tbl: [ROUNDS]u8 = undefined;
    var rc: u8 = 0;
    for (0..ROUNDS) |r| {
        const fb: u8 = ((rc >> 5) ^ (rc >> 4) ^ 1) & 1;
        rc = ((rc << 1) | fb) & 0x3f;
        rc_tbl[r] = rc;
    }
    break :blk rc_tbl;
};

const TWEAKEY_PERM = [16]usize{ 9, 15, 8, 13, 10, 14, 12, 11, 0, 1, 2, 3, 4, 5, 6, 7 };

pub fn initTables() void {
    tk_mem_reset();
    tk_upload_tables(@intFromPtr(&SBOX_8), @intFromPtr(&INV_SBOX_8), @intFromPtr(&ROUND_CONSTANTS));
}

pub fn bankDigest() u64 {
    return tk_bank_digest();
}

fn lfsrTk2(x: u8) u8 {
    return (x << 1) | (((x >> 7) ^ (x >> 5)) & 1);
}

fn lfsrTk3(x: u8) u8 {
    return (x >> 1) | (((x & 1) ^ ((x >> 6) & 1)) << 7);
}

/// Precomputes 40 round tweakeys (8 bytes per round) for SKINNY-128-384+
/// and confines the schedule inside non-exported memory64 segment 1.
pub fn scheduleTweakey384(slot: u32, tk1_in: *const [16]u8, tk2_in: *const [16]u8, tk3_in: *const [16]u8) void {
    var tk1 = tk1_in.*;
    var tk2 = tk2_in.*;
    var tk3 = tk3_in.*;
    var rk_buf: [ROUNDS * 8]u8 align(8) = undefined;

    for (0..ROUNDS) |r| {
        const off = r * 8;
        for (0..8) |i| {
            rk_buf[off + i] = tk1[i] ^ tk2[i] ^ tk3[i];
        }
        var n1: [16]u8 = undefined;
        var n2: [16]u8 = undefined;
        var n3: [16]u8 = undefined;
        for (0..16) |i| {
            const p = TWEAKEY_PERM[i];
            n1[i] = tk1[p];
            n2[i] = tk2[p];
            n3[i] = tk3[p];
        }
        for (0..8) |i| {
            n2[i] = lfsrTk2(n2[i]);
            n3[i] = lfsrTk3(n3[i]);
        }
        tk1 = n1;
        tk2 = n2;
        tk3 = n3;
    }
    tk_store_schedule(slot, @intFromPtr(&rk_buf));
}

fn shiftRows(state: *[16]u8) void {
    const tmp: [16]u8 = state.*;
    // Row 0: no shift
    // Row 1: right by 1
    state[4] = tmp[7];
    state[5] = tmp[4];
    state[6] = tmp[5];
    state[7] = tmp[6];
    // Row 2: right by 2
    state[8] = tmp[10];
    state[9] = tmp[11];
    state[10] = tmp[8];
    state[11] = tmp[9];
    // Row 3: right by 3
    state[12] = tmp[13];
    state[13] = tmp[14];
    state[14] = tmp[15];
    state[15] = tmp[12];
}

fn invShiftRows(state: *[16]u8) void {
    const tmp: [16]u8 = state.*;
    state[4] = tmp[5];
    state[5] = tmp[6];
    state[6] = tmp[7];
    state[7] = tmp[4];

    state[8] = tmp[10];
    state[9] = tmp[11];
    state[10] = tmp[8];
    state[11] = tmp[9];

    state[12] = tmp[15];
    state[13] = tmp[12];
    state[14] = tmp[13];
    state[15] = tmp[14];
}

fn mixColumns(state: *[16]u8) void {
    for (0..4) |c| {
        const a0 = state[c];
        const a1 = state[4 + c];
        const a2 = state[8 + c];
        const a3 = state[12 + c];
        const t = a1 ^ a2;
        state[c] = a0 ^ a2 ^ a3;
        state[4 + c] = a0;
        state[8 + c] = t;
        state[12 + c] = a0 ^ a2;
    }
}

fn invMixColumns(state: *[16]u8) void {
    for (0..4) |c| {
        const b0 = state[c];
        const b1 = state[4 + c];
        const b2 = state[8 + c];
        const b3 = state[12 + c];
        state[c] = b1;
        state[4 + c] = b1 ^ b2 ^ b3;
        state[8 + c] = b1 ^ b3;
        state[12 + c] = b0 ^ b3;
    }
}

pub fn encryptBlock(slot: u32, block: *[16]u8) void {
    var state: [16]u8 align(8) = block.*;
    for (0..ROUNDS) |r| {
        tk_sub_bytes_mem(@intFromPtr(&state), 0);
        tk_add_round_tweakey(@intFromPtr(&state), slot, @intCast(r));
        shiftRows(&state);
        mixColumns(&state);
    }
    block.* = state;
}

pub fn decryptBlock(slot: u32, block: *[16]u8) void {
    var state: [16]u8 align(8) = block.*;
    var r: usize = ROUNDS;
    while (r > 0) {
        r -= 1;
        invMixColumns(&state);
        invShiftRows(&state);
        tk_add_round_tweakey(@intFromPtr(&state), slot, @intCast(r));
        tk_sub_bytes_mem(@intFromPtr(&state), 1);
    }
    block.* = state;
}
