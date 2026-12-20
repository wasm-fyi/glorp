const std = @import("std");
const bt4 = @import("bt4.zig");
const lzma = @import("lzma_model.zig");

pub const kMaxChunkUncomp: usize = 16384; // 16 KiB per LZMA2 chunk
pub const kMaxChunkComp: usize = 16384;

pub const ChunkPlan = struct {
    size: usize,
    props: lzma.LzmaProps,
    force_dict_reset: bool,
    force_props_update: bool,
};

pub const EncodeSummary = struct {
    compressed_len: usize,
    lzma_chunks: u32,
    passthrough_chunks: u32,
    dict_resets: u32,
    stats: lzma.LzmaStats,
};

pub const DecodeSummary = struct {
    decoded_len: usize,
    lzma_chunks: u32,
    passthrough_chunks: u32,
    dict_resets: u32,
    ok: bool,
};

pub const Lzma2Engine = struct {
    mf: bt4.Bt4MatchFinder,
    enc_state: lzma.LzmaState,
    dec_state: lzma.LzmaState,
    staging: [kMaxChunkComp]u8,

    /// Encode `input` according to `plans` into an authentic XZ/LZMA2 stream in `out`.
    /// Automatically falls back to LZMA2 uncompressed passthrough chunks (0x01 / 0x02)
    /// whenever an LZMA-coded chunk fails to beat the raw chunk size.
    pub fn encodeStream(
        self: *Lzma2Engine,
        input: []const u8,
        plans: []const ChunkPlan,
        out: []u8,
    ) ?EncodeSummary {
        self.mf.reset();
        self.mf.resetStats();
        self.enc_state.resetState();

        var summary = EncodeSummary{
            .compressed_len = 0,
            .lzma_chunks = 0,
            .passthrough_chunks = 0,
            .dict_resets = 0,
            .stats = .{},
        };

        var out_pos: usize = 0;
        var in_pos: usize = 0;
        var dict_start: usize = 0;
        var need_dict_reset = true;
        var need_props = true;
        var need_state_reset = true;

        for (plans) |plan| {
            if (in_pos >= input.len) break;
            const chunk_len = @min(@min(plan.size, kMaxChunkUncomp), input.len - in_pos);
            if (chunk_len == 0) continue;
            const chunk_end = in_pos + chunk_len;

            const do_dict_reset = need_dict_reset or plan.force_dict_reset;
            const do_props = do_dict_reset or need_props or plan.force_props_update;
            const do_state_reset = do_props or need_state_reset;

            if (do_dict_reset) {
                self.mf.reset();
                dict_start = in_pos;
                summary.dict_resets += 1;
            }
            if (do_props) {
                self.enc_state.setProps(plan.props);
            }
            if (do_state_reset) {
                self.enc_state.resetState();
            }

            // Attempt LZMA compression into staging buffer (bounded strictly below chunk_len - 4
            // so passthrough triggers whenever compression does not save header overhead).
            const budget = if (chunk_len > 6) chunk_len - 5 else 0;
            const mf_pos_before = self.mf.pos;
            const comp_opt = if (budget > 0)
                self.enc_state.encodeChunk(
                    &self.mf,
                    input,
                    dict_start,
                    in_pos,
                    chunk_end,
                    self.staging[0..budget],
                    &summary.stats,
                )
            else
                null;

            if (comp_opt) |comp_len| {
                // Emit LZMA compressed chunk header:
                // control byte: 0x80 | (reset_mode << 5) | ((uncomp - 1) >> 16)
                // reset_mode: 3 = dict+state+props, 2 = state+props, 1 = state, 0 = none
                const reset_mode: u8 = if (do_dict_reset)
                    3
                else if (do_props)
                    2
                else if (do_state_reset)
                    1
                else
                    0;

                const header_len: usize = if (do_props) 6 else 5;
                if (out_pos + header_len + comp_len + 1 > out.len) return null;

                const u_m1: u32 = @intCast(chunk_len - 1);
                const c_m1: u32 = @intCast(comp_len - 1);
                out[out_pos] = 0x80 | (reset_mode << 5) | @as(u8, @intCast((u_m1 >> 16) & 0x1F));
                out[out_pos + 1] = @truncate(u_m1 >> 8);
                out[out_pos + 2] = @truncate(u_m1);
                out[out_pos + 3] = @truncate(c_m1 >> 8);
                out[out_pos + 4] = @truncate(c_m1);
                out_pos += 5;

                if (do_props) {
                    out[out_pos] = plan.props.encodeByte();
                    out_pos += 1;
                }

                @memcpy(out[out_pos .. out_pos + comp_len], self.staging[0..comp_len]);
                out_pos += comp_len;

                need_dict_reset = false;
                need_props = false;
                need_state_reset = false;
                summary.lzma_chunks += 1;
            } else {
                // Incompressible chunk: ensure BT4 matchfinder has ingested the entire chunk
                // so subsequent LZMA chunks can still match against this passthrough history.
                const ingested: usize = @intCast(self.mf.pos - mf_pos_before);
                if (ingested < chunk_len) {
                    self.mf.skip(input, in_pos + ingested, chunk_end, chunk_len - ingested);
                }

                // Emit LZMA2 uncompressed passthrough chunk:
                // 0x01 = uncompressed + dict reset, 0x02 = uncompressed, no dict reset
                if (out_pos + 3 + chunk_len + 1 > out.len) return null;
                const u_m1: u32 = @intCast(chunk_len - 1);
                out[out_pos] = if (do_dict_reset) 0x01 else 0x02;
                out[out_pos + 1] = @truncate(u_m1 >> 8);
                out[out_pos + 2] = @truncate(u_m1);
                out_pos += 3;

                @memcpy(out[out_pos .. out_pos + chunk_len], input[in_pos..chunk_end]);
                out_pos += chunk_len;

                need_dict_reset = false;
                // Since encoder state mutated during the aborted attempt, force state reset on next LZMA chunk
                need_state_reset = true;
                summary.passthrough_chunks += 1;
            }

            in_pos = chunk_end;
        }

        // End of LZMA2 stream marker
        if (out_pos >= out.len) return null;
        out[out_pos] = 0x00;
        out_pos += 1;

        summary.compressed_len = out_pos;
        return summary;
    }

    /// Decode an XZ/LZMA2 stream from `compressed` into `out_buf`.
    pub fn decodeStream(self: *Lzma2Engine, compressed: []const u8, out_buf: []u8) DecodeSummary {
        self.dec_state.resetState();
        var res = DecodeSummary{
            .decoded_len = 0,
            .lzma_chunks = 0,
            .passthrough_chunks = 0,
            .dict_resets = 0,
            .ok = false,
        };

        var in_pos: usize = 0;
        var out_pos: usize = 0;
        var dict_start: usize = 0;
        var have_props = false;

        while (in_pos < compressed.len) {
            const ctrl = compressed[in_pos];
            in_pos += 1;

            if (ctrl == 0x00) {
                res.decoded_len = out_pos;
                res.ok = true;
                return res;
            }

            if (ctrl == 0x01 or ctrl == 0x02) {
                if (in_pos + 2 > compressed.len) return res;
                const u_len: usize = ((@as(usize, compressed[in_pos]) << 8) | @as(usize, compressed[in_pos + 1])) + 1;
                in_pos += 2;
                if (in_pos + u_len > compressed.len or out_pos + u_len > out_buf.len) return res;

                if (ctrl == 0x01) {
                    dict_start = out_pos;
                    res.dict_resets += 1;
                }
                @memcpy(out_buf[out_pos .. out_pos + u_len], compressed[in_pos .. in_pos + u_len]);
                in_pos += u_len;
                out_pos += u_len;
                res.passthrough_chunks += 1;
                continue;
            }

            if ((ctrl & 0x80) != 0) {
                if (in_pos + 4 > compressed.len) return res;
                const reset_mode: u8 = (ctrl >> 5) & 0x03;
                const u_hi: usize = @as(usize, ctrl & 0x1F) << 16;
                const u_len: usize = (u_hi | (@as(usize, compressed[in_pos]) << 8) | @as(usize, compressed[in_pos + 1])) + 1;
                const c_len: usize = ((@as(usize, compressed[in_pos + 2]) << 8) | @as(usize, compressed[in_pos + 3])) + 1;
                in_pos += 4;

                if (reset_mode == 3) {
                    dict_start = out_pos;
                    res.dict_resets += 1;
                }
                if (reset_mode >= 2) {
                    if (in_pos >= compressed.len) return res;
                    const props = lzma.LzmaProps.decodeByte(compressed[in_pos]) orelse return res;
                    in_pos += 1;
                    self.dec_state.setProps(props);
                    have_props = true;
                }
                if (!have_props) return res;
                if (reset_mode >= 1) {
                    self.dec_state.resetState();
                }

                if (in_pos + c_len > compressed.len or out_pos + u_len > out_buf.len) return res;
                if (!self.dec_state.decodeChunk(
                    compressed[in_pos .. in_pos + c_len],
                    out_buf,
                    dict_start,
                    out_pos,
                    u_len,
                )) {
                    return res;
                }
                in_pos += c_len;
                out_pos += u_len;
                res.lzma_chunks += 1;
                continue;
            }

            // Invalid LZMA2 control byte
            return res;
        }

        return res;
    }
};
