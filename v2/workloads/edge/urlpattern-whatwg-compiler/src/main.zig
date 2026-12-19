const std = @import("std");
const comp = @import("compiler.zig");
const match = @import("matcher.zig");

var g_arena_buf: [512 * 1024]u8 = undefined;

inline fn fnv64U64(h_in: u64, v_in: u64) u64 {
    var h = h_in;
    var v = v_in;
    for (0..8) |_| {
        h ^= v & 0xFF;
        h *%= 1099511628211;
        v >>= 8;
    }
    return h;
}

inline fn fnv64Bytes(h_in: u64, data: []const u8) u64 {
    var h = h_in;
    for (data) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}

fn findCapture(res: match.ExecResult, kind: comp.ComponentKind, name: []const u8) ?[]const u8 {
    for (res.captures) |c| {
        if (c.component == kind and std.mem.eql(u8, c.name, name)) {
            return c.value;
        }
    }
    return null;
}

fn runWorkload(allocator: std.mem.Allocator) !u64 {
    var h: u64 = 14695981039346656037;

    // Compile 8 realistic edge CDN / API Gateway URLPattern routes
    const p1 = try comp.compilePatternString(
        allocator,
        "https://:tenant.api.glorp.edge:8443/v:ver(\\d+)/users/:userId([a-z0-9-]+){/orders/:orderId}?",
        null,
        false,
    );
    const p2 = try comp.compilePatternString(
        allocator,
        "https://*.cdn.glorp.edge/assets/:bucket/*.(png|webp|avif)",
        null,
        true,
    );
    const p3 = try comp.compilePatternString(
        allocator,
        "/api/v:major(\\d+).:minor(\\d+)/items/:slug+",
        "https://gateway.glorp.edge",
        false,
    );
    const p4 = try comp.compilePatternString(
        allocator,
        "http{s}?://:user::pass@internal.glorp.edge/admin/*?token=:tok([A-Za-z0-9_]+)#sec-:sec",
        null,
        false,
    );
    const p5 = try comp.compilePatternInit(allocator, .{
        .protocol = "https",
        .hostname = "(eu|us)-:pop([a-z]{3}-[0-9]{2}).edge.glorp.net",
        .pathname = "/edge/kv/:ns/keys/:key*",
        .search = "ttl=:ttl(\\d{1,6})",
    }, false);

    // Self-check assertions on structured captures
    {
        const r1a = try match.execUrl(allocator, p1, "https://acme.api.glorp.edge:8443/v2/users/usr-991a/orders/ord-42");
        if (!r1a.matched) return 0xDEAD0001;
        if (!std.mem.eql(u8, findCapture(r1a, .hostname, "tenant") orelse "", "acme")) return 0xDEAD0002;
        if (!std.mem.eql(u8, findCapture(r1a, .pathname, "ver") orelse "", "2")) return 0xDEAD0003;
        if (!std.mem.eql(u8, findCapture(r1a, .pathname, "orderId") orelse "", "ord-42")) return 0xDEAD0004;

        // Optional {/orders/:orderId}? omitted
        const r1b = try match.execUrl(allocator, p1, "https://beta.api.glorp.edge:8443/v12/users/u-77");
        if (!r1b.matched) return 0xDEAD0005;
        if (findCapture(r1b, .pathname, "orderId") != null) return 0xDEAD0006;

        // Non-numeric version rejected by (\d+)
        const r1c = try match.execUrl(allocator, p1, "https://acme.api.glorp.edge:8443/vX/users/u-1");
        if (r1c.matched) return 0xDEAD0007;

        // Case-insensitive extension alternation
        const r2a = try match.execUrl(allocator, p2, "https://media.us.cdn.glorp.edge/assets/hero/2026/banner.WEBP");
        if (!r2a.matched) return 0xDEAD0008;
        if (!std.mem.eql(u8, findCapture(r2a, .hostname, "0") orelse "", "media.us")) return 0xDEAD0009;
        if (!std.mem.eql(u8, findCapture(r2a, .pathname, "bucket") orelse "", "hero")) return 0xDEAD000A;

        // Multi-segment + quantifier on :slug+
        const r3a = try match.execUrl(allocator, p3, "https://gateway.glorp.edge/api/v3.14/items/electronics/audio/dac-pro");
        if (!r3a.matched) return 0xDEAD000B;
        if (!std.mem.eql(u8, findCapture(r3a, .pathname, "slug") orelse "", "electronics/audio/dac-pro")) return 0xDEAD000C;

        // Userinfo + query + hash
        const r4a = try match.execUrl(allocator, p4, "https://svc:s3cr3t@internal.glorp.edge/admin/logs/tail?token=tok_AbC99#sec-audit");
        if (!r4a.matched) return 0xDEAD000D;
        if (!std.mem.eql(u8, findCapture(r4a, .username, "user") orelse "", "svc")) return 0xDEAD000E;
        if (!std.mem.eql(u8, findCapture(r4a, .search, "tok") orelse "", "tok_AbC99")) return 0xDEAD000F;
        if (!std.mem.eql(u8, findCapture(r4a, .hash, "sec") orelse "", "audit")) return 0xDEAD0010;

        // URLPatternInit structured pattern
        const r5a = try match.execUrl(allocator, p5, "https://eu-fra-04.edge.glorp.net/edge/kv/sessions/keys/a/b/c?ttl=3600");
        if (!r5a.matched) return 0xDEAD0011;
        if (!std.mem.eql(u8, findCapture(r5a, .hostname, "pop") orelse "", "fra-04")) return 0xDEAD0012;
        if (!std.mem.eql(u8, findCapture(r5a, .search, "ttl") orelse "", "3600")) return 0xDEAD0013;
    }

    const patterns = [_]comp.CompiledURLPattern{ p1, p2, p3, p4, p5 };
    const urls = [_][]const u8{
        "https://acme.api.glorp.edge:8443/v2/users/usr-991a/orders/ord-42",
        "https://beta.api.glorp.edge:8443/v12/users/u-77",
        "https://acme.api.glorp.edge:8443/vX/users/u-1",
        "https://media.us.cdn.glorp.edge/assets/hero/2026/banner.webp",
        "https://img.eu.cdn.glorp.edge/assets/thumb/avatar.avif",
        "https://img.eu.cdn.glorp.edge/assets/thumb/avatar.gif",
        "https://gateway.glorp.edge/api/v3.14/items/electronics/audio/dac-pro",
        "https://gateway.glorp.edge/api/v3.14/items/",
        "https://svc:s3cr3t@internal.glorp.edge/admin/logs/tail?token=tok_AbC99#sec-audit",
        "http://internal.glorp.edge/admin/metrics?token=abc123#sec-cpu",
        "https://eu-fra-04.edge.glorp.net/edge/kv/sessions/keys/a/b/c?ttl=3600",
        "https://us-iad-12.edge.glorp.net/edge/kv/flags/keys/feat?ttl=90",
        "https://ap-tok-01.edge.glorp.net/edge/kv/flags/keys/feat?ttl=90",
        "https://very-long-subdomain-for-simd128-path-scanning.cdn.glorp.edge/assets/static/bundle-0001-chunk.png",
    };

    for (0..12) |round| {
        for (patterns, 0..) |pat, pi| {
            for (urls, 0..) |u, ui| {
                const res = try match.execUrl(allocator, pat, u);
                h = fnv64U64(h, @as(u64, @intFromBool(res.matched)) ^ (@as(u64, pi) << 8) ^ (@as(u64, ui) << 16) ^ @as(u64, round));
                if (res.matched) {
                    h = fnv64U64(h, res.captures.len);
                    for (res.captures) |cap| {
                        h = fnv64U64(h, @intFromEnum(cap.component));
                        h = fnv64Bytes(h, cap.name);
                        h = fnv64Bytes(h, cap.value);
                    }
                }
            }
        }
    }

    return h;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    return runWorkload(fba.allocator()) catch 0xDEADFFFF;
}
