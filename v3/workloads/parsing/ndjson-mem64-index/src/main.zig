const std = @import("std");
const indexer = @import("indexer.zig");

const LOG_BUF_CAP: usize = 256 * 1024;
const MAX_OFFSETS: usize = 8192;

var log_arena: [LOG_BUF_CAP]u8 align(16) = undefined;
var offset_table: [MAX_OFFSETS]u64 align(16) = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn appendSlice(buf: []u8, pos: *usize, s: []const u8) void {
    if (pos.* + s.len > buf.len) return;
    @memcpy(buf[pos.* .. pos.* + s.len], s);
    pos.* += s.len;
}

fn appendU64Dec(buf: []u8, pos: *usize, v_in: u64) void {
    var tmp: [24]u8 = undefined;
    var v = v_in;
    var n: usize = 0;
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

fn synthesizeNdjsonDump(buf: []u8, seed: u64, inject_corrupt: bool) usize {
    var rng = seed;
    var pos: usize = 0;
    const methods = [_][]const u8{ "GET", "POST", "PUT", "DELETE" };
    const paths = [_][]const u8{ "/v3/parse", "/v3/index", "/api/query?q=a\\\"b", "/metrics/ndjson" };
    const regions = [_][]const u8{ "us-west-2", "eu-central-1", "ap-northeast-1" };

    var rec: u64 = 0;
    while (pos + 256 < buf.len) : (rec += 1) {
        const r = splitmix64(&rng);
        const m = methods[r % methods.len];
        const p = paths[(r >> 4) % paths.len];
        const reg = regions[(r >> 8) % regions.len];
        const status: u64 = if ((r & 0x1F) == 0) 503 else 200;
        const lat_us: u64 = (r >> 12) & 0x3FFF;

        appendSlice(buf, &pos, "{\"ts\":");
        appendU64Dec(buf, &pos, 1734500000000 + rec * 17);
        appendSlice(buf, &pos, ",\"method\":\"");
        appendSlice(buf, &pos, m);
        appendSlice(buf, &pos, "\",\"path\":\"");
        appendSlice(buf, &pos, p);
        appendSlice(buf, &pos, "\",\"meta\":{\"region\":\"");
        appendSlice(buf, &pos, reg);
        appendSlice(buf, &pos, "\",\"note\":\"esc\\\\\\\"ok\\\"\",\"status\":");
        appendU64Dec(buf, &pos, status);
        appendSlice(buf, &pos, ",\"lat_us\":");
        appendU64Dec(buf, &pos, lat_us);
        if (inject_corrupt and rec == 17) {
            // Deliberately unclosed object for delimiter validator coverage
            appendSlice(buf, &pos, "}\n");
        } else {
            appendSlice(buf, &pos, "}}\n");
        }
    }
    return pos;
}

export fn benchmark() u64 {
    var acc: u64 = 14695981039346656037;

    // Stream 8 segments simulating multi-GB memory64 offsets (> 4 GiB)
    var seg: u64 = 0;
    while (seg < 8) : (seg += 1) {
        const virtual_base: u64 = 0x0000_0001_0000_0000 + seg * 0x0000_0000_4000_0000;
        const len = synthesizeNdjsonDump(&log_arena, 0xA11CE_6400 + seg, seg == 3);
        const st = indexer.indexNdjsonChunk(log_arena[0..len], virtual_base, &offset_table);

        // Expect exactly 1 invalid object on seg == 3, 0 otherwise
        const expected_bad: u64 = if (seg == 3) 1 else 0;
        if (st.invalid_objects != expected_bad) {
            return 0xDEAD_4000 + seg;
        }
        if (st.records_indexed == 0 or st.escaped_quotes == 0) {
            return 0xDEAD_4100 + seg;
        }

        // Verify 64-bit offsets are strictly monotonic and >= 4 GiB
        const count: usize = @min(@as(usize, @intCast(st.records_indexed)), offset_table.len);
        var i: usize = 1;
        while (i < count) : (i += 1) {
            if (offset_table[i] <= offset_table[i - 1] or offset_table[i] < virtual_base) {
                return 0xDEAD_4200 + seg;
            }
        }

        var h = std.hash.XxHash64.init(acc);
        h.update(std.mem.asBytes(&st.records_indexed));
        h.update(std.mem.asBytes(&st.valid_objects));
        h.update(std.mem.asBytes(&st.invalid_objects));
        h.update(std.mem.asBytes(&st.escaped_quotes));
        h.update(std.mem.asBytes(&st.table_hash));
        acc = h.final();
    }

    return acc;
}
