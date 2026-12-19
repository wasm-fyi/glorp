const std = @import("std");

extern fn csv_classify_16_relaxed(ptr: [*]const u8) u64;

// 6 MiB memory64 static workspace (dataset buffer + 64-bit row-offset vector)
const DATA_CAP: usize = 4 * 1024 * 1024;
const MAX_ROWS: usize = 128 * 1024;

var g_csv_buf: [DATA_CAP]u8 align(16) = undefined;
var g_row_offsets: [MAX_ROWS]u64 align(16) = undefined;
var g_row_fields: [MAX_ROWS]u32 align(16) = undefined;

// Branchless 16-bit prefix-XOR for quote parity across a 16-byte SIMD chunk.
inline fn prefixXor16(m: u16) u16 {
    var x = m;
    x ^= x << 1;
    x ^= x << 2;
    x ^= x << 4;
    x ^= x << 8;
    return x;
}

const IndexResult = struct {
    num_rows: usize,
    total_fields: u64,
    total_quotes: u64,
    eof_in_quote: bool,
};

// Multi-GB virtual offset support: base_voff represents the 64-bit byte offset in a >4 GiB file!
fn indexCsvChunked(
    data: []const u8,
    base_voff: u64,
    out_offsets: []u64,
    out_fields: []u32,
) IndexResult {
    var num_rows: usize = 0;
    var total_fields: u64 = 0;
    var total_quotes: u64 = 0;
    var prev_in_quote: u16 = 0;
    var cur_row_fields: u32 = 1;
    var row_started: bool = false;

    if (data.len > 0) {
        out_offsets[0] = base_voff;
        row_started = true;
    }

    var pos: usize = 0;
    while (pos + 16 <= data.len) : (pos += 16) {
        const packed_masks = csv_classify_16_relaxed(data.ptr + pos);
        const q_mask: u16 = @truncate(packed_masks);
        const c_mask: u16 = @truncate(packed_masks >> 16);
        const n_mask: u16 = @truncate(packed_masks >> 32);

        total_quotes += @popCount(q_mask);

        // Inclusive prefix-XOR gives inside-quote parity for every byte in chunk
        const in_quote_local: u16 = prefixXor16(q_mask);
        const in_quote: u16 = in_quote_local ^ prev_in_quote;
        prev_in_quote = if ((in_quote & 0x8000) != 0) 0xFFFF else 0;

        // Unquoted structural delimiters (note: for "" escaped quotes, parity flips twice -> outside at second ")
        const unquoted_commas: u16 = c_mask & ~in_quote;
        const unquoted_nls: u16 = n_mask & ~in_quote;

        if (unquoted_nls == 0) {
            cur_row_fields += @popCount(unquoted_commas);
        } else {
            // Walk structural bits in this 16-byte lane
            var events: u16 = unquoted_commas | unquoted_nls;
            while (events != 0) {
                const bit_idx: u4 = @intCast(@ctz(events));
                const bit_mask: u16 = @as(u16, 1) << bit_idx;
                if ((unquoted_commas & bit_mask) != 0) {
                    cur_row_fields += 1;
                }
                if ((unquoted_nls & bit_mask) != 0) {
                    if (num_rows < out_fields.len) {
                        out_fields[num_rows] = cur_row_fields;
                    }
                    total_fields += cur_row_fields;
                    num_rows += 1;
                    cur_row_fields = 1;

                    const next_pos: usize = pos + @as(usize, bit_idx) + 1;
                    if (next_pos < data.len and num_rows < out_offsets.len) {
                        out_offsets[num_rows] = base_voff + @as(u64, next_pos);
                        row_started = true;
                    } else {
                        row_started = false;
                    }
                }
                events &= events - 1;
            }
        }
    }

    // Scalar tail (< 16 bytes)
    var in_q: bool = prev_in_quote != 0;
    while (pos < data.len) : (pos += 1) {
        const b = data[pos];
        if (b == '"') {
            in_q = !in_q;
            total_quotes += 1;
        } else if (!in_q) {
            if (b == ',') {
                cur_row_fields += 1;
            } else if (b == '\n') {
                if (num_rows < out_fields.len) {
                    out_fields[num_rows] = cur_row_fields;
                }
                total_fields += cur_row_fields;
                num_rows += 1;
                cur_row_fields = 1;
                if (pos + 1 < data.len and num_rows < out_offsets.len) {
                    out_offsets[num_rows] = base_voff + @as(u64, pos + 1);
                    row_started = true;
                } else {
                    row_started = false;
                }
            }
        }
    }

    if (row_started) {
        if (num_rows < out_fields.len) {
            out_fields[num_rows] = cur_row_fields;
        }
        total_fields += cur_row_fields;
        num_rows += 1;
    }

    return .{
        .num_rows = num_rows,
        .total_fields = total_fields,
        .total_quotes = total_quotes,
        .eof_in_quote = in_q,
    };
}

// Reference scalar RFC 4180 verifier to prove SIMD parity scanner is 100% exact
fn verifyScalarCsv(data: []const u8, base_voff: u64, offsets: []const u64, fields: []const u32, simd_rows: usize) bool {
    var row_idx: usize = 0;
    var cur_fields: u32 = 1;
    var in_quote = false;
    var row_started = false;

    if (data.len > 0) {
        if (offsets[0] != base_voff) return false;
        row_started = true;
    }

    var i: usize = 0;
    while (i < data.len) : (i += 1) {
        const b = data[i];
        if (b == '"') {
            in_quote = !in_quote;
        } else if (!in_quote) {
            if (b == ',') {
                cur_fields += 1;
            } else if (b == '\n') {
                if (row_idx >= simd_rows or fields[row_idx] != cur_fields) return false;
                row_idx += 1;
                cur_fields = 1;
                if (i + 1 < data.len) {
                    if (row_idx >= simd_rows or offsets[row_idx] != base_voff + @as(u64, i + 1)) return false;
                    row_started = true;
                } else {
                    row_started = false;
                }
            }
        }
    }
    if (row_started) {
        if (row_idx >= simd_rows or fields[row_idx] != cur_fields) return false;
        row_idx += 1;
    }
    return row_idx == simd_rows;
}

fn appendBytes(buf: []u8, pos: *usize, s: []const u8) void {
    const end = pos.* + s.len;
    if (end > buf.len) return;
    @memcpy(buf[pos.*..end], s);
    pos.* = end;
}

fn appendU64Dec(buf: []u8, pos: *usize, val: u64) void {
    var tmp: [24]u8 = undefined;
    var n: usize = 0;
    var v = val;
    if (v == 0) {
        tmp[0] = '0';
        n = 1;
    } else {
        while (v > 0) : (v /= 10) {
            tmp[n] = @intCast('0' + (v % 10));
            n += 1;
        }
    }
    var i: usize = 0;
    while (i < n) : (i += 1) {
        if (pos.* < buf.len) {
            buf[pos.*] = tmp[n - 1 - i];
            pos.* += 1;
        }
    }
}

fn buildSyntheticHugeCsv(buf: []u8, seed: u64) usize {
    var pos: usize = 0;
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();

    appendBytes(buf, &pos, "id,region,payload,amount,notes,tags\n");

    const regions = [_][]const u8{ "us-east-1", "eu-west-2", "ap-northeast-1", "sa-east-1" };
    const notes_pool = [_][]const u8{
        "\"ok, standard\"",
        "\"multi\nline, note\"",
        "\"escaped \"\"quote\"\" here\"",
        "plain_note",
        "\"{\"\"k\"\":1,\"\"v\"\":\"\"a,b\"\"}\"",
        "",
    };

    var row: u64 = 1;
    while (pos + 256 < buf.len and row <= 24000) : (row += 1) {
        const r = rand.int(u64);
        appendU64Dec(buf, &pos, row);
        appendBytes(buf, &pos, ",");
        appendBytes(buf, &pos, regions[@intCast(r & 3)]);
        appendBytes(buf, &pos, ",\"item_");
        appendU64Dec(buf, &pos, r & 0xFFFF);
        appendBytes(buf, &pos, ",v2\",");
        appendU64Dec(buf, &pos, (r >> 16) & 0xFFFFF);
        appendBytes(buf, &pos, ",");
        appendBytes(buf, &pos, notes_pool[@intCast((r >> 36) % notes_pool.len)]);
        appendBytes(buf, &pos, ",");
        if ((r & 7) == 0) {
            appendBytes(buf, &pos, "\"alpha,beta\ngamma\"");
        } else {
            appendBytes(buf, &pos, "fast");
        }
        if ((r & 1) == 0) {
            appendBytes(buf, &pos, "\r\n");
        } else {
            appendBytes(buf, &pos, "\n");
        }
    }
    return pos;
}

export fn benchmark() u64 {
    const csv_len = buildSyntheticHugeCsv(&g_csv_buf, 0x4353_5636_3400_0041);
    const data = g_csv_buf[0..csv_len];

    // Simulate indexing a 12.5 GiB offset slice in memory64!
    const virtual_base: u64 = 0x0000_0003_2000_0000;
    const res = indexCsvChunked(data, virtual_base, &g_row_offsets, &g_row_fields);

    if (!verifyScalarCsv(data, virtual_base, &g_row_offsets, &g_row_fields, res.num_rows)) {
        return 0xBAD0_0000_0000_0001;
    }

    // Hash the 64-bit row-offset vector and per-row field counts using Wyhash
    const off_hash = std.hash.Wyhash.hash(
        0x4353_565F_4F46_4653,
        std.mem.sliceAsBytes(g_row_offsets[0..res.num_rows]),
    );
    const fld_hash = std.hash.Wyhash.hash(
        0x4353_565F_464C_4453,
        std.mem.sliceAsBytes(g_row_fields[0..res.num_rows]),
    );

    var h: u64 = 0xCBF29CE484222325;
    h = (h ^ off_hash) *% 0x100000001B3;
    h = (h ^ fld_hash) *% 0x100000001B3;
    h = (h ^ @as(u64, res.num_rows)) *% 0x100000001B3;
    h = (h ^ res.total_fields) *% 0x100000001B3;
    h = (h ^ res.total_quotes) *% 0x100000001B3;
    return h;
}
