const std = @import("std");
const coer = @import("coer.zig");
const v2x = @import("v2x.zig");

var heap_buf: [256 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fillDeterministic(dst: []u8, rng: *u64) void {
    var i: usize = 0;
    while (i < dst.len) {
        const v = splitmix64(rng);
        var bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &bytes, v, .little);
        const take = @min(8, dst.len - i);
        @memcpy(dst[i .. i + take], bytes[0..take]);
        i += take;
    }
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    const bsm_buf = alloc.alloc(u8, 4096) catch return 0xDEAD0001;
    const pdu_buf = alloc.alloc(u8, 8192) catch return 0xDEAD0002;
    const reenc_buf = alloc.alloc(u8, 8192) catch return 0xDEAD0003;
    const path_hist = alloc.alloc(u8, 192) catch return 0xDEAD0004;
    const cert0 = alloc.alloc(u8, 180) catch return 0xDEAD0005;
    const cert1 = alloc.alloc(u8, 96) catch return 0xDEAD0006;

    var rng: u64 = 0x16092A2026C0E201;
    fillDeterministic(path_hist, &rng);
    fillDeterministic(cert0, &rng);
    fillDeterministic(cert1, &rng);

    var acc: u64 = 14695981039346656037;

    for (0..32) |round| {
        const bsm = v2x.BasicSafetyMessage{
            .msg_cnt = @intCast(round & 0x7F),
            .temp_id = .{ 0xDE, 0xAD, 0xBA, @intCast(round & 0xFF) },
            .sec_mark = @intCast((round * 100) % 60000),
            .lat = 373860517 + @as(i32, @intCast(round * 15)),
            .lon = -1220838511 - @as(i32, @intCast(round * 20)),
            .elev = 420 + @as(u16, @intCast(round)),
            .speed = 1250 + @as(u16, @intCast(round * 5)),
            .heading = 9000 + @as(u16, @intCast(round * 3)),
            .angle = -12,
            .accel_lon = 145,
            .accel_lat = -30,
            .yaw_rate = 18,
            .brakes = 0x0410,
            .width = 195,
            .length = 465,
            .path_history = if ((round & 1) == 0) path_hist else null,
            .event_flags = if ((round & 3) == 0) 0x0080 else null,
        };

        var bw = coer.CoerWriter.init(bsm_buf);
        bsm.encode(&bw) catch return 0xDEAD0010;
        const bsm_bytes = bw.written();

        // Decode BSM back and verify exact fields
        var br = coer.CoerReader.init(bsm_bytes);
        const bsm_dec = v2x.BasicSafetyMessage.decode(&br) catch return 0xDEAD0011;
        if (br.pos != bsm_bytes.len or bsm_dec.lat != bsm.lat or bsm_dec.msg_cnt != bsm.msg_cnt) {
            return 0xDEAD0012;
        }

        // Wrap inside IEEE 1609.2 SignedData COER envelope
        var sig_r: [32]u8 = undefined;
        var sig_s: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bsm_bytes, &sig_r, .{});
        std.crypto.hash.sha2.Sha256.hash(&sig_r, &sig_s, .{});

        const certs = [_][]const u8{ cert0, cert1 };
        const pdu = v2x.Ieee1609SignedData{
            .protocol_version = 3,
            .hash_alg_id = 0, // sha256
            .header_info = .{
                .psid = 0x20, // BSM PSID
                .generation_time = 725000000000000 + @as(u64, round) * 100000,
                .expiry_time = null,
                .generation_location = .{
                    .latitude = bsm.lat,
                    .longitude = bsm.lon,
                    .elevation = bsm.elev,
                },
            },
            .tbs_payload = bsm_bytes,
            .signer = if ((round % 4) == 0)
                .{ .cert_chain = &certs }
            else
                .{ .digest = sig_r[0..8].* },
            .sig_r = sig_r,
            .sig_s = sig_s,
        };

        var pw = coer.CoerWriter.init(pdu_buf);
        pdu.encode(&pw) catch return 0xDEAD0020;
        const pdu_bytes = pw.written();

        // Decode IEEE 1609.2 PDU back & re-encode to verify canonical byte-exact determinism
        var scratch: [4][]const u8 = undefined;
        var pr = coer.CoerReader.init(pdu_bytes);
        const pdu_dec = v2x.Ieee1609SignedData.decode(&pr, &scratch) catch return 0xDEAD0021;
        if (pr.pos != pdu_bytes.len or pdu_dec.header_info.psid != 0x20) {
            return 0xDEAD0022;
        }

        var rw = coer.CoerWriter.init(reenc_buf);
        pdu_dec.encode(&rw) catch return 0xDEAD0023;
        if (!std.mem.eql(u8, pdu_bytes, rw.written())) {
            return 0xDEAD0024;
        }

        acc = std.hash.XxHash64.hash(acc, pdu_bytes);
    }

    return acc;
}
