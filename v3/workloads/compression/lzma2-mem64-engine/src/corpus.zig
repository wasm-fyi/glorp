const std = @import("std");

pub const kChunk0Len: usize = 14336; // Structured JSON telemetry log
pub const kChunk1Len: usize = 14336; // Repeating structured assembly/IR text (shares vocabulary & patterns)
pub const kChunk2Len: usize = 10240; // High-entropy incompressible ChaCha-like stream (triggers passthrough)
pub const kChunk3Len: usize = 14336; // Delta-encoded binary sensor/table records
pub const kChunk4Len: usize = 12288; // Mixed JSON + binary frame archive (after dictionary reset)
pub const kTotalCorpusLen: usize = kChunk0Len + kChunk1Len + kChunk2Len + kChunk3Len + kChunk4Len;

const SplitMix64 = struct {
    state: u64,

    fn next(self: *SplitMix64) u64 {
        self.state +%= 0x9E37_79B9_7F4A_7C15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xBF58_476D_1CE4_E5B9;
        z = (z ^ (z >> 27)) *% 0x94D0_49BB_1331_11EB;
        return z ^ (z >> 31);
    }
};

fn writeSlice(dst: []u8, pos: *usize, src: []const u8) void {
    const avail = dst.len - pos.*;
    const n = @min(avail, src.len);
    if (n > 0) {
        @memcpy(dst[pos.* .. pos.* + n], src[0..n]);
        pos.* += n;
    }
}

fn writeDec(dst: []u8, pos: *usize, val: u32) void {
    var tmp: [12]u8 = undefined;
    var v = val;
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
    var i: usize = n;
    while (i > 0) {
        i -= 1;
        if (pos.* < dst.len) {
            dst[pos.*] = tmp[i];
            pos.* += 1;
        }
    }
}

/// Synthesize a deterministic 5-chunk multi-regime corpus into `buf[0..kTotalCorpusLen]`.
pub fn generateCorpus(buf: []u8) void {
    var rng = SplitMix64{ .state = 0x4C5A_4D41_325F_3634 };

    // Chunk 0: JSON telemetry log with repeating keys, service names, status codes, latencies
    {
        const slice = buf[0..kChunk0Len];
        var p: usize = 0;
        const services = [_][]const u8{ "edge-router", "kv-shard", "wasm-worker", "blob-store", "auth-gate" };
        const methods = [_][]const u8{ "GET", "POST", "PUT", "DELETE" };
        const paths = [_][]const u8{ "/v3/chunks/encode", "/v3/chunks/decode", "/v3/health", "/v3/metrics/bt4", "/v3/stream/sync" };
        var seq: u32 = 1000;
        while (p < slice.len) : (seq += 1) {
            const r = rng.next();
            writeSlice(slice, &p, "{\"ts\":1760");
            writeDec(slice, &p, 100000 + seq * 7);
            writeSlice(slice, &p, ",\"svc\":\"");
            writeSlice(slice, &p, services[@intCast(r & 3)]);
            if ((r & 16) != 0) writeSlice(slice, &p, "-eu");
            writeSlice(slice, &p, "\",\"method\":\"");
            writeSlice(slice, &p, methods[@intCast((r >> 8) & 3)]);
            writeSlice(slice, &p, "\",\"path\":\"");
            writeSlice(slice, &p, paths[@intCast((r >> 12) % paths.len)]);
            writeSlice(slice, &p, "\",\"status\":");
            writeDec(slice, &p, if ((r & 31) == 0) 503 else 200);
            writeSlice(slice, &p, ",\"lat_us\":");
            writeDec(slice, &p, @intCast(120 + ((r >> 20) & 511)));
            writeSlice(slice, &p, ",\"bytes\":");
            writeDec(slice, &p, @intCast(256 + ((r >> 30) & 4095)));
            writeSlice(slice, &p, "}\n");
        }
    }

    // Chunk 1: Pseudo-Wasm / SSA IR text with repeating instructions and local registers
    {
        const start = kChunk0Len;
        const slice = buf[start .. start + kChunk1Len];
        var p: usize = 0;
        const ops = [_][]const u8{
            "  (local.set $t0 (i64.add (local.get $ptr) (i64.const 16)))\n",
            "  (local.set $t1 (i64.load align=8 (local.get $t0)))\n",
            "  (local.set $acc (i64.xor (local.get $acc) (i64.rotl (local.get $t1) (i64.const 13))))\n",
            "  (memory.copy (local.get $dst) (local.get $src) (i64.const 64))\n",
            "  (br_if $loop (i64.lt_u (local.get $idx) (local.get $limit)))\n",
            "  (i32.store (local.get $son_ptr) (local.get $cur_match))\n",
        };
        var fn_id: u32 = 0;
        while (p < slice.len) : (fn_id += 1) {
            writeSlice(slice, &p, "(func $kernel_");
            writeDec(slice, &p, fn_id);
            writeSlice(slice, &p, " (param $ptr i64) (param $limit i64) (result i64)\n");
            var j: usize = 0;
            while (j < 6 and p < slice.len) : (j += 1) {
                const idx: usize = @intCast((rng.next() + fn_id + j) % ops.len);
                writeSlice(slice, &p, ops[idx]);
            }
            writeSlice(slice, &p, "  (local.get $acc)\n)\n");
        }
    }

    // Chunk 2: High-entropy incompressible pseudorandom bytes (triggers LZMA2 passthrough!)
    {
        const start = kChunk0Len + kChunk1Len;
        const slice = buf[start .. start + kChunk2Len];
        var i: usize = 0;
        while (i + 8 <= slice.len) : (i += 8) {
            const v = rng.next();
            std.mem.writeInt(u64, slice[i..][0..8], v, .little);
        }
        while (i < slice.len) : (i += 1) {
            slice[i] = @truncate(rng.next());
        }
    }

    // Chunk 3: Structured 32-byte binary telemetry records with repeating headers & smooth deltas
    {
        const start = kChunk0Len + kChunk1Len + kChunk2Len;
        const slice = buf[start .. start + kChunk3Len];
        var i: usize = 0;
        var rec: u32 = 0;
        var temp_q: i32 = 2250;
        var pressure_q: i32 = 101325;
        while (i + 32 <= slice.len) : ({
            i += 32;
            rec += 1;
        }) {
            const r = rng.next();
            temp_q += @as(i32, @intCast(r & 7)) - 3;
            pressure_q += @as(i32, @intCast((r >> 4) & 15)) - 7;
            // Fixed magic header + channel + sequence + smooth metrics + repeated tag
            slice[i + 0] = 0xAA;
            slice[i + 1] = 0x55;
            slice[i + 2] = @truncate(rec & 0x0F);
            slice[i + 3] = 0x01;
            std.mem.writeInt(u32, slice[i + 4 ..][0..4], rec, .little);
            std.mem.writeInt(i32, slice[i + 8 ..][0..4], temp_q, .little);
            std.mem.writeInt(i32, slice[i + 12 ..][0..4], pressure_q, .little);
            std.mem.writeInt(u32, slice[i + 16 ..][0..4], (rec & 0x3F) * 1024, .little);
            std.mem.writeInt(u32, slice[i + 20 ..][0..4], 0x00FF_00FF, .little);
            @memcpy(slice[i + 24 .. i + 32], "MEM64BT4");
        }
        while (i < slice.len) : (i += 1) {
            slice[i] = 0xEE;
        }
    }

    // Chunk 4: Post-reset mixed archive echoing fragments from chunk 0 + run patterns
    {
        const start = kChunk0Len + kChunk1Len + kChunk2Len + kChunk3Len;
        const slice = buf[start .. start + kChunk4Len];
        var p: usize = 0;
        var k: u32 = 0;
        while (p < slice.len) : (k += 1) {
            // Mix short runs, repeated tokens, and echoes of chunk 0
            if ((k & 3) == 0) {
                const run_len = @min(slice.len - p, 24 + @as(usize, @intCast(k & 31)));
                @memset(slice[p .. p + run_len], @truncate('A' + (k % 26)));
                p += run_len;
            } else {
                const off: usize = @intCast((rng.next() % (kChunk0Len - 96)));
                const copy_len = @min(slice.len - p, 64 + @as(usize, @intCast(k & 31)));
                @memcpy(slice[p .. p + copy_len], buf[off .. off + copy_len]);
                p += copy_len;
            }
        }
    }
}
