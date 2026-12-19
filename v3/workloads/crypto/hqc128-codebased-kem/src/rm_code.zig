//! Duplicated 3x RM(1, 7) [384, 8] Reed-Muller Encoder & Integer FHT Decoder.

pub const RM_BYTES_PER_SYM: usize = 48; // 384 bits = 3 * 128 bits

pub fn rmEncodeByte(byte: u8, out48: *[RM_BYTES_PER_SYM]u8) void {
    var rm128: [16]u8 = @splat(0);
    const msb: u8 = (byte >> 7) & 1;
    const low7: u8 = byte & 0x7F;
    for (0..128) |i| {
        const dot: u8 = @popCount(low7 & @as(u8, @intCast(i))) & 1;
        const bit = msb ^ dot;
        if (bit != 0) {
            rm128[i >> 3] |= @as(u8, 1) << @intCast(i & 7);
        }
    }
    @memcpy(out48[0..16], &rm128);
    @memcpy(out48[16..32], &rm128);
    @memcpy(out48[32..48], &rm128);
}

pub fn rmDecodeByte(in48: *const [RM_BYTES_PER_SYM]u8) u8 {
    var fht: [128]i32 = undefined;
    for (0..128) |i| {
        const byte_idx = i >> 3;
        const bit_shift: u3 = @intCast(i & 7);
        const b0: i32 = (in48[byte_idx] >> bit_shift) & 1;
        const b1: i32 = (in48[16 + byte_idx] >> bit_shift) & 1;
        const b2: i32 = (in48[32 + byte_idx] >> bit_shift) & 1;
        const sum = b0 + b1 + b2;
        fht[i] = 3 - 2 * sum;
    }

    // 7-stage Fast Walsh-Hadamard Transform
    var half: usize = 1;
    while (half < 128) : (half <<= 1) {
        const step = half << 1;
        var i: usize = 0;
        while (i < 128) : (i += step) {
            for (0..half) |j| {
                const a = fht[i + j];
                const b = fht[i + j + half];
                fht[i + j] = a + b;
                fht[i + j + half] = a - b;
            }
        }
    }

    var best_idx: usize = 0;
    var best_abs: i32 = -1;
    var best_val: i32 = 0;
    for (0..128) |u| {
        const val = fht[u];
        const abs_v = if (val < 0) -val else val;
        if (abs_v > best_abs) {
            best_abs = abs_v;
            best_idx = u;
            best_val = val;
        }
    }

    var decoded: u8 = @intCast(best_idx);
    if (best_val < 0) decoded |= 0x80;
    return decoded;
}

pub fn rmRsEncode(msg: *const [16]u8, out_bytes: *[46 * RM_BYTES_PER_SYM]u8) void {
    const rs = @import("gf8_rs.zig");
    var rs_cw: [rs.RS_N]u8 = undefined;
    rs.rsEncode(msg, &rs_cw);
    for (0..rs.RS_N) |i| {
        const slice: *[RM_BYTES_PER_SYM]u8 = out_bytes[i * RM_BYTES_PER_SYM ..][0..RM_BYTES_PER_SYM];
        rmEncodeByte(rs_cw[i], slice);
    }
}

pub fn rmRsDecode(in_bytes: *const [46 * RM_BYTES_PER_SYM]u8, msg_out: *[16]u8) !void {
    const rs = @import("gf8_rs.zig");
    var rs_rx: [rs.RS_N]u8 = undefined;
    for (0..rs.RS_N) |i| {
        const slice: *const [RM_BYTES_PER_SYM]u8 = in_bytes[i * RM_BYTES_PER_SYM ..][0..RM_BYTES_PER_SYM];
        rs_rx[i] = rmDecodeByte(slice);
    }
    try rs.rsDecode(&rs_rx, msg_out);
}
