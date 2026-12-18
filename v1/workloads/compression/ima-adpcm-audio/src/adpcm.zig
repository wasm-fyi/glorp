const tables = @import("tables.zig");
const STEP_TABLE = tables.STEP_TABLE;
const INDEX_TABLE = tables.INDEX_TABLE;

pub const AdpcmState = struct {
    predictor: i32,
    index: i32,
};

pub inline fn clampSample(v: i32) i32 {
    if (v > 32767) return 32767;
    if (v < -32768) return -32768;
    return v;
}

pub inline fn clampIndex(idx: i32) i32 {
    if (idx < 0) return 0;
    if (idx > 88) return 88;
    return idx;
}

pub fn encodeNibble(state: *AdpcmState, sample: i16) u4 {
    var step = STEP_TABLE[@intCast(state.index)];
    var diff: i32 = @as(i32, sample) - state.predictor;
    var nibble: u4 = 0;

    if (diff < 0) {
        nibble = 8;
        diff = -diff;
    }

    var vpdiff: i32 = step >> 3;
    if (diff >= step) {
        nibble |= 4;
        diff -= step;
        vpdiff += step;
    }
    step >>= 1;
    if (diff >= step) {
        nibble |= 2;
        diff -= step;
        vpdiff += step;
    }
    step >>= 1;
    if (diff >= step) {
        nibble |= 1;
        vpdiff += step;
    }

    if ((nibble & 8) != 0) {
        state.predictor -= vpdiff;
    } else {
        state.predictor += vpdiff;
    }
    state.predictor = clampSample(state.predictor);
    state.index = clampIndex(state.index + @as(i32, INDEX_TABLE[nibble]));
    return nibble;
}

pub fn decodeNibble(state: *AdpcmState, nibble: u4) i16 {
    const step = STEP_TABLE[@intCast(state.index)];
    var vpdiff: i32 = step >> 3;
    if ((nibble & 4) != 0) vpdiff += step;
    if ((nibble & 2) != 0) vpdiff += step >> 1;
    if ((nibble & 1) != 0) vpdiff += step >> 2;

    if ((nibble & 8) != 0) {
        state.predictor -= vpdiff;
    } else {
        state.predictor += vpdiff;
    }
    state.predictor = clampSample(state.predictor);
    state.index = clampIndex(state.index + @as(i32, INDEX_TABLE[nibble]));
    return @intCast(state.predictor);
}

// Encodes mono PCM samples into standard IMA block format:
// [0..2]: initial predictor i16 LE, [2]: initial step index, [3]: 0,
// followed by packed 4-bit nibbles (low nibble first).
// Returns total compressed bytes written and final encoder state.
pub fn encodeMonoBlock(
    samples: []const i16,
    initial_index: i32,
    out: []u8,
    final_state: *AdpcmState,
) usize {
    if (samples.len == 0) return 0;
    const idx0 = clampIndex(initial_index);
    const pred0: i16 = samples[0];
    const u_pred0: u16 = @bitCast(pred0);
    out[0] = @intCast(u_pred0 & 0xFF);
    out[1] = @intCast((u_pred0 >> 8) & 0xFF);
    out[2] = @intCast(idx0);
    out[3] = 0;

    var state = AdpcmState{
        .predictor = @as(i32, pred0),
        .index = idx0,
    };

    var out_pos: usize = 4;
    var i: usize = 1;
    while (i + 1 < samples.len) : (i += 2) {
        const lo = encodeNibble(&state, samples[i]);
        const hi = encodeNibble(&state, samples[i + 1]);
        out[out_pos] = @as(u8, lo) | (@as(u8, hi) << 4);
        out_pos += 1;
    }
    if (i < samples.len) {
        const lo = encodeNibble(&state, samples[i]);
        out[out_pos] = @as(u8, lo);
        out_pos += 1;
    }
    final_state.* = state;
    return out_pos;
}

pub fn decodeMonoBlock(
    encoded: []const u8,
    num_samples: usize,
    out_samples: []i16,
    final_state: *AdpcmState,
) bool {
    if (num_samples == 0 or encoded.len < 4) return false;
    const u_pred0: u16 = @as(u16, encoded[0]) | (@as(u16, encoded[1]) << 8);
    const pred0: i16 = @bitCast(u_pred0);
    const idx0: i32 = @as(i32, encoded[2]);
    if (idx0 < 0 or idx0 > 88) return false;

    var state = AdpcmState{
        .predictor = @as(i32, pred0),
        .index = idx0,
    };
    out_samples[0] = pred0;

    var in_pos: usize = 4;
    var i: usize = 1;
    while (i < num_samples) {
        if (in_pos >= encoded.len) return false;
        const packed_byte = encoded[in_pos];
        in_pos += 1;

        const lo: u4 = @intCast(packed_byte & 0x0F);
        out_samples[i] = decodeNibble(&state, lo);
        i += 1;

        if (i < num_samples) {
            const hi: u4 = @intCast((packed_byte >> 4) & 0x0F);
            out_samples[i] = decodeNibble(&state, hi);
            i += 1;
        }
    }
    final_state.* = state;
    return true;
}

// Encodes interleaved stereo PCM (L, R, L, R...) with 8-byte header (4B L + 4B R)
// and standard 4-byte-per-channel (8 nibbles) interleaved chunks.
pub fn encodeStereoBlock(
    pcm_lr: []const i16,
    num_frames: usize,
    out: []u8,
    final_l: *AdpcmState,
    final_r: *AdpcmState,
) usize {
    if (num_frames == 0) return 0;
    const l0 = pcm_lr[0];
    const r0 = pcm_lr[1];
    const ul0: u16 = @bitCast(l0);
    const ur0: u16 = @bitCast(r0);

    out[0] = @intCast(ul0 & 0xFF);
    out[1] = @intCast((ul0 >> 8) & 0xFF);
    out[2] = 0;
    out[3] = 0;
    out[4] = @intCast(ur0 & 0xFF);
    out[5] = @intCast((ur0 >> 8) & 0xFF);
    out[6] = 0;
    out[7] = 0;

    var st_l = AdpcmState{ .predictor = l0, .index = 0 };
    var st_r = AdpcmState{ .predictor = r0, .index = 0 };

    var out_pos: usize = 8;
    var f: usize = 1;
    // Chunk of 8 frames per channel -> 4 bytes L then 4 bytes R
    while (f + 7 < num_frames) : (f += 8) {
        var b: usize = 0;
        while (b < 4) : (b += 1) {
            const n0 = encodeNibble(&st_l, pcm_lr[(f + b * 2) * 2]);
            const n1 = encodeNibble(&st_l, pcm_lr[(f + b * 2 + 1) * 2]);
            out[out_pos + b] = @as(u8, n0) | (@as(u8, n1) << 4);
        }
        out_pos += 4;
        b = 0;
        while (b < 4) : (b += 1) {
            const n0 = encodeNibble(&st_r, pcm_lr[(f + b * 2) * 2 + 1]);
            const n1 = encodeNibble(&st_r, pcm_lr[(f + b * 2 + 1) * 2 + 1]);
            out[out_pos + b] = @as(u8, n0) | (@as(u8, n1) << 4);
        }
        out_pos += 4;
    }
    // Tail frames packed byte-wise (L byte, R byte) if not divisible by 8
    while (f < num_frames) {
        const l_lo = encodeNibble(&st_l, pcm_lr[f * 2]);
        const r_lo = encodeNibble(&st_r, pcm_lr[f * 2 + 1]);
        var l_hi: u4 = 0;
        var r_hi: u4 = 0;
        if (f + 1 < num_frames) {
            l_hi = encodeNibble(&st_l, pcm_lr[(f + 1) * 2]);
            r_hi = encodeNibble(&st_r, pcm_lr[(f + 1) * 2 + 1]);
            f += 2;
        } else {
            f += 1;
        }
        out[out_pos] = @as(u8, l_lo) | (@as(u8, l_hi) << 4);
        out[out_pos + 1] = @as(u8, r_lo) | (@as(u8, r_hi) << 4);
        out_pos += 2;
    }

    final_l.* = st_l;
    final_r.* = st_r;
    return out_pos;
}

pub fn decodeStereoBlock(
    encoded: []const u8,
    num_frames: usize,
    out_lr: []i16,
    final_l: *AdpcmState,
    final_r: *AdpcmState,
) bool {
    if (num_frames == 0 or encoded.len < 8) return false;
    const ul0: u16 = @as(u16, encoded[0]) | (@as(u16, encoded[1]) << 8);
    const ur0: u16 = @as(u16, encoded[4]) | (@as(u16, encoded[5]) << 8);
    const l0: i16 = @bitCast(ul0);
    const r0: i16 = @bitCast(ur0);
    const idx_l0: i32 = @as(i32, encoded[2]);
    const idx_r0: i32 = @as(i32, encoded[6]);
    if (idx_l0 > 88 or idx_r0 > 88) return false;

    out_lr[0] = l0;
    out_lr[1] = r0;
    var st_l = AdpcmState{ .predictor = l0, .index = idx_l0 };
    var st_r = AdpcmState{ .predictor = r0, .index = idx_r0 };

    var in_pos: usize = 8;
    var f: usize = 1;
    while (f + 7 < num_frames) : (f += 8) {
        if (in_pos + 8 > encoded.len) return false;
        var b: usize = 0;
        while (b < 4) : (b += 1) {
            const byte = encoded[in_pos + b];
            out_lr[(f + b * 2) * 2] = decodeNibble(&st_l, @intCast(byte & 0x0F));
            out_lr[(f + b * 2 + 1) * 2] = decodeNibble(&st_l, @intCast((byte >> 4) & 0x0F));
        }
        in_pos += 4;
        b = 0;
        while (b < 4) : (b += 1) {
            const byte = encoded[in_pos + b];
            out_lr[(f + b * 2) * 2 + 1] = decodeNibble(&st_r, @intCast(byte & 0x0F));
            out_lr[(f + b * 2 + 1) * 2 + 1] = decodeNibble(&st_r, @intCast((byte >> 4) & 0x0F));
        }
        in_pos += 4;
    }
    while (f < num_frames) {
        if (in_pos + 2 > encoded.len) return false;
        const bl = encoded[in_pos];
        const br = encoded[in_pos + 1];
        in_pos += 2;
        out_lr[f * 2] = decodeNibble(&st_l, @intCast(bl & 0x0F));
        out_lr[f * 2 + 1] = decodeNibble(&st_r, @intCast(br & 0x0F));
        f += 1;
        if (f < num_frames) {
            out_lr[f * 2] = decodeNibble(&st_l, @intCast((bl >> 4) & 0x0F));
            out_lr[f * 2 + 1] = decodeNibble(&st_r, @intCast((br >> 4) & 0x0F));
            f += 1;
        }
    }

    final_l.* = st_l;
    final_r.* = st_r;
    return true;
}
