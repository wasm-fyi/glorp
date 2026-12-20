const std = @import("std");
const uri = @import("uri.zig");

var g_arena_buf: [512 * 1024]u8 = undefined;

fn verifyRfc3986Vectors(alloc: std.mem.Allocator, hasher: *std.hash.Fnv1a_64) bool {
    const base_str = "http://a/b/c/d;p?q";
    const base = uri.parseUriReference(base_str) catch return false;

    const Case = struct { ref: []const u8, exp: []const u8 };
    const normal_and_abnormal = [_]Case{
        // RFC 3986 Section 5.4.1 Normal Examples
        .{ .ref = "g:h", .exp = "g:h" },
        .{ .ref = "g", .exp = "http://a/b/c/g" },
        .{ .ref = "./g", .exp = "http://a/b/c/g" },
        .{ .ref = "g/", .exp = "http://a/b/c/g/" },
        .{ .ref = "/g", .exp = "http://a/g" },
        .{ .ref = "//g", .exp = "http://g" },
        .{ .ref = "?y", .exp = "http://a/b/c/d;p?y" },
        .{ .ref = "g?y", .exp = "http://a/b/c/g?y" },
        .{ .ref = "#s", .exp = "http://a/b/c/d;p?q#s" },
        .{ .ref = "g#s", .exp = "http://a/b/c/g#s" },
        .{ .ref = "g?y#s", .exp = "http://a/b/c/g?y#s" },
        .{ .ref = ";x", .exp = "http://a/b/c/;x" },
        .{ .ref = "g;x", .exp = "http://a/b/c/g;x" },
        .{ .ref = "g;x?y#s", .exp = "http://a/b/c/g;x?y#s" },
        .{ .ref = "", .exp = "http://a/b/c/d;p?q" },
        .{ .ref = ".", .exp = "http://a/b/c/" },
        .{ .ref = "./", .exp = "http://a/b/c/" },
        .{ .ref = "..", .exp = "http://a/b/" },
        .{ .ref = "../", .exp = "http://a/b/" },
        .{ .ref = "../g", .exp = "http://a/b/g" },
        .{ .ref = "../..", .exp = "http://a/" },
        .{ .ref = "../../", .exp = "http://a/" },
        .{ .ref = "../../g", .exp = "http://a/g" },
        // RFC 3986 Section 5.4.2 Abnormal Examples
        .{ .ref = "../../../g", .exp = "http://a/g" },
        .{ .ref = "../../../../g", .exp = "http://a/g" },
        .{ .ref = "/./g", .exp = "http://a/g" },
        .{ .ref = "/../g", .exp = "http://a/g" },
        .{ .ref = "g.", .exp = "http://a/b/c/g." },
        .{ .ref = ".g", .exp = "http://a/b/c/.g" },
        .{ .ref = "g..", .exp = "http://a/b/c/g.." },
        .{ .ref = "..g", .exp = "http://a/b/c/..g" },
        .{ .ref = "./../g", .exp = "http://a/b/g" },
        .{ .ref = "./g/.", .exp = "http://a/b/c/g/" },
        .{ .ref = "g/./h", .exp = "http://a/b/c/g/h" },
        .{ .ref = "g/../h", .exp = "http://a/b/c/h" },
        .{ .ref = "g;x=1/./y", .exp = "http://a/b/c/g;x=1/y" },
        .{ .ref = "g;x=1/../y", .exp = "http://a/b/c/y" },
        .{ .ref = "g?y/./x", .exp = "http://a/b/c/g?y/./x" },
        .{ .ref = "g?y/../x", .exp = "http://a/b/c/g?y/../x" },
        .{ .ref = "g#s/./x", .exp = "http://a/b/c/g#s/./x" },
        .{ .ref = "g#s/../x", .exp = "http://a/b/c/g#s/../x" },
        .{ .ref = "http:g", .exp = "http:g" },
    };

    for (normal_and_abnormal) |tc| {
        const resolved = uri.resolveReference(alloc, base, tc.ref, true) catch return false;
        const text = uri.recomposeUri(alloc, resolved) catch return false;
        if (!std.mem.eql(u8, text, tc.exp)) return false;
        hasher.update(text);
    }

    // Non-strict resolution of "http:g"
    const non_strict = uri.resolveReference(alloc, base, "http:g", false) catch return false;
    const ns_text = uri.recomposeUri(alloc, non_strict) catch return false;
    if (!std.mem.eql(u8, ns_text, "http://a/b/c/g")) return false;
    hasher.update(ns_text);

    // IPv6, IPv4-mapped IPv6, IPvFuture, ZoneID & normalization checks
    const uv6 = uri.parseUriReference("HTTP://user:pass@[2001:db8::1%25eth0]:8443/%7Ealice/%2fsub/../%62ob?k=%3d%7a#sec") catch return false;
    if (uv6.host_kind != .ipv6 or uv6.port.? != 8443) return false;
    const norm6 = uri.normalizeUri(alloc, uv6) catch return false;
    if (!std.mem.eql(u8, norm6, "http://user:pass@[2001:db8::1%25eth0]:8443/~alice/bob?k=%3Dz#sec")) return false;
    hasher.update(norm6);

    const u6m = uri.parseUriReference("https://[::ffff:192.0.2.128]/v1/items") catch return false;
    if (u6m.host_kind != .ipv6) return false;

    const ufut = uri.parseUriReference("http://[vA.fe80::1+en0]/") catch return false;
    if (ufut.host_kind != .ipv_future) return false;

    // Percent decoding
    const dec = uri.percentDecode(alloc, "hello%20world%21%2F%7E", true) catch return false;
    if (!std.mem.eql(u8, dec, "hello world!/~")) return false;
    hasher.update(dec);

    // Invalid URI rejections
    const bad_uris = [_][]const u8{
        "http://[2001:db8:::1]/",
        "http://[2001:db8::1::2]/",
        "http://[1:2:3:4:5:6:7:8:9]/",
        "http://[::ffff:999.0.0.1]/",
        "http://host:70000/",
        "http://host/bad%ZZpct",
        "1http://bad-scheme/",
        "http://[::1/",
    };
    for (bad_uris) |bad| {
        if (uri.parseUriReference(bad)) |_| {
            return false;
        } else |_| {}
    }

    return true;
}

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    var hasher = std.hash.Fnv1a_64.init();
    if (!verifyRfc3986Vectors(alloc, &hasher)) {
        return 0xDEAD0001;
    }

    const base_uris = [_][]const u8{
        "https://api.example.com:8443/v2/tenants/acme/orders?active=true#top",
        "http://[2001:db8:85a3::8a2e:370:7334]:8080/cluster/nodes/01/metrics",
        "urn:isbn:0451450523",
        "s3://data-lake.internal/warehouse/2026/12/partition_01/",
    };

    const rel_refs = [_][]const u8{
        "../items/42?expand=true",
        "./../../%7Eadmin/./status%2fhealth",
        "//cdn.example.net/assets/app%20v1.wasm#sha",
        "?page=3&sort=%64esc",
        "/root/./a/../b/c%2Fleaf",
        "sub/./deep/../end",
    };

    var parsed_bases: [base_uris.len]uri.UriComponents = undefined;
    for (base_uris, 0..) |bu, i| {
        parsed_bases[i] = uri.parseUriReference(bu) catch return 0xDEAD0002;
    }

    var rng: u64 = 0x3986_CAFE_BABE_0001;
    var scratch: [256]u8 = undefined;

    for (0..64) |step| {
        // Reset sub-arena periodically while preserving idempotency
        if (fba.end_index > 384 * 1024) {
            fba.reset();
        }
        const b = parsed_bases[step % base_uris.len];
        const r = rel_refs[(step + @as(usize, @truncate(splitmix64(&rng) % rel_refs.len))) % rel_refs.len];

        const resolved = uri.resolveReference(alloc, b, r, true) catch return 0xDEAD0003;
        const norm = uri.normalizeUri(alloc, resolved) catch return 0xDEAD0004;
        hasher.update(norm);

        // Re-parse normalized URI and decode query/path
        const reparsed = uri.parseUriReference(norm) catch return 0xDEAD0005;
        const dec_path = uri.percentDecode(alloc, reparsed.path, true) catch return 0xDEAD0006;
        hasher.update(dec_path);
        if (reparsed.query) |q| {
            const dec_q = uri.percentDecode(alloc, q, true) catch return 0xDEAD0007;
            hasher.update(dec_q);
        }

        // Also synthesize a random IPv6 / reg-name URI and parse + normalize
        const w = splitmix64(&rng);
        const syn = std.fmt.bufPrint(
            &scratch,
            "HTTPS://User%7E{x}@[2001:db8:{x}::{x}]:{d}/%61pi/v{d}/../%64ata?k={x}",
            .{
                @as(u16, @truncate(w)),
                @as(u16, @truncate(w >> 16)),
                @as(u16, @truncate((w >> 32) | 1)),
                @as(u16, @truncate(1024 + (w % 60000))),
                @as(u8, @truncate((w >> 48) % 9)),
                @as(u32, @truncate(w >> 24)),
            },
        ) catch return 0xDEAD0008;

        const syn_u = uri.parseUriReference(syn) catch return 0xDEAD0009;
        const syn_norm = uri.normalizeUri(alloc, syn_u) catch return 0xDEAD000A;
        hasher.update(syn_norm);
    }

    return hasher.final();
}
