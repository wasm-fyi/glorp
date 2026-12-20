const std = @import("std");
const radix = @import("radix4_trie.zig");

pub const KVRecord = struct {
    key_buf: [64]u8,
    key_len: u8,
    val: u64,
    active: bool,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn appendStr(dst: []u8, pos: *usize, s: []const u8) void {
    @memcpy(dst[pos.* .. pos.* + s.len], s);
    pos.* += s.len;
}

fn appendDec(dst: []u8, pos: *usize, v: u64) void {
    var tmp: [20]u8 = undefined;
    var n: usize = 0;
    var x = v;
    if (x == 0) {
        dst[pos.*] = '0';
        pos.* += 1;
        return;
    }
    while (x > 0) : (x /= 10) {
        tmp[n] = @intCast('0' + (x % 10));
        n += 1;
    }
    while (n > 0) {
        n -= 1;
        dst[pos.*] = tmp[n];
        pos.* += 1;
    }
}

pub fn synthesizeRecords(out: []KVRecord) usize {
    var rng: u64 = 0x5261_6469_7834_4B56;
    var count: usize = 0;

    // 1. Hierarchical catalog paths + parent prefix entries (for LPM queries)
    const services = [_][]const u8{ "/api/v1", "/api/v2", "/catalog", "/metrics" };
    const tenants = [_][]const u8{ "/t0", "/t1", "/t2", "/t3" };
    const resources = [_][]const u8{ "/tables/", "/indexes/", "/wal/", "/shards/" };

    for (services, 0..) |svc, si| {
        if (count >= out.len) break;
        var pos: usize = 0;
        appendStr(&out[count].key_buf, &pos, svc);
        out[count].key_len = @intCast(pos);
        out[count].val = 1000 + @as(u64, si);
        out[count].active = true;
        count += 1;

        for (tenants, 0..) |ten, ti| {
            if (count >= out.len) break;
            pos = 0;
            appendStr(&out[count].key_buf, &pos, svc);
            appendStr(&out[count].key_buf, &pos, ten);
            out[count].key_len = @intCast(pos);
            out[count].val = 2000 + @as(u64, si * 10 + ti);
            out[count].active = true;
            count += 1;

            for (resources, 0..) |res, ri| {
                var item: usize = 0;
                while (item < 12 and count < out.len) : (item += 1) {
                    pos = 0;
                    appendStr(&out[count].key_buf, &pos, svc);
                    appendStr(&out[count].key_buf, &pos, ten);
                    appendStr(&out[count].key_buf, &pos, res);
                    appendDec(&out[count].key_buf, &pos, splitmix64(&rng) & 0xFF);
                    appendStr(&out[count].key_buf, &pos, "/p");
                    appendDec(&out[count].key_buf, &pos, item + ri * 16);
                    out[count].key_len = @intCast(pos);
                    out[count].val = (splitmix64(&rng) & 0xFFFF_FFFF) + 1;
                    out[count].active = true;
                    count += 1;
                }
            }
        }
    }

    // 2. Binary big-endian composite keys (table_id:u16 | row_id:u32) to stress sub-byte dibit splits
    var k: usize = 0;
    while (k < 512 and count < out.len) : (k += 1) {
        const r = splitmix64(&rng);
        const tbl: u16 = @intCast(r & 7);
        const row: u32 = @intCast((r >> 8) & 0xFFFFF);
        out[count].key_buf[0] = 'B';
        out[count].key_buf[1] = @intCast((tbl >> 8) & 0xFF);
        out[count].key_buf[2] = @intCast(tbl & 0xFF);
        out[count].key_buf[3] = @intCast((row >> 24) & 0xFF);
        out[count].key_buf[4] = @intCast((row >> 16) & 0xFF);
        out[count].key_buf[5] = @intCast((row >> 8) & 0xFF);
        out[count].key_buf[6] = @intCast(row & 0xFF);
        out[count].key_len = 7;
        out[count].val = r ^ 0xCAFE_BABE_1234_5678;
        out[count].active = true;
        count += 1;
    }

    return count;
}
