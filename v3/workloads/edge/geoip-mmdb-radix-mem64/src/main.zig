const std = @import("std");
const spec = @import("mmdb_spec.zig");
const decoder = @import("mmdb_decoder.zig");
const builder_mod = @import("mmdb_builder.zig");

var arena_buf: [8 * 1024 * 1024]u8 = undefined;

const CitySeed = struct {
    iso: []const u8,
    city: []const u8,
    asn: u32,
    lat: f64,
    lon: f64,
    anycast: bool,
};

const CITIES = [_]CitySeed{
    .{ .iso = "US", .city = "San Jose", .asn = 13335, .lat = 37.3382, .lon = -121.8863, .anycast = true },
    .{ .iso = "DE", .city = "Frankfurt", .asn = 24940, .lat = 50.1109, .lon = 8.6821, .anycast = false },
    .{ .iso = "JP", .city = "Tokyo", .asn = 2516, .lat = 35.6762, .lon = 139.6503, .anycast = true },
    .{ .iso = "FR", .city = "Paris", .asn = 16276, .lat = 48.8566, .lon = 2.3522, .anycast = false },
    .{ .iso = "NL", .city = "Amsterdam", .asn = 12859, .lat = 52.3676, .lon = 4.9041, .anycast = true },
    .{ .iso = "SG", .city = "Singapore", .asn = 7473, .lat = 1.3521, .lon = 103.8198, .anycast = true },
    .{ .iso = "GB", .city = "London", .asn = 2856, .lat = 51.5072, .lon = -0.1276, .anycast = false },
    .{ .iso = "BR", .city = "Sao Paulo", .asn = 26615, .lat = -23.5505, .lon = -46.6333, .anycast = false },
};

fn buildPopulatedDb(
    alloc: std.mem.Allocator,
    record_size: u16,
    ip_version: u16,
) ![]u8 {
    var b = try builder_mod.MmdbBuilder.init(alloc);
    var country_cache = std.StringHashMap(u32).init(alloc);

    var prng = std.Random.DefaultPrng.init(@as(u64, 0x9E37_79B9_7F4A_7C15) +% record_size);
    const rand = prng.random();

    // Insert 128 IPv4 prefixes (mapped as ::ffff:a.b.c.d when ip_version == 6!)
    for (0..128) |i| {
        const c = CITIES[i % CITIES.len];
        const tenant_128: u128 = (@as(u128, 0xCAFE_BABE_0000_0001) << 64) | (@as(u128, i) *% 0x100000001b3) | 1;
        const data_off = try b.addGeoRecord(
            c.iso,
            c.city,
            c.asn + @as(u32, @intCast(i)),
            tenant_128,
            c.lat,
            c.lon,
            c.anycast,
            &country_cache,
        );
        const a: u8 = @intCast(10 + ((i >> 3) & 0x3F));
        const b_oct: u8 = @intCast((i * 19) & 0xFF);
        const c_oct: u8 = @intCast((i * 37) & 0xF0);
        const plen: usize = 17 + (i % 8); // /17 .. /24

        if (ip_version == 6) {
            var v6: [16]u8 = @splat(0);
            // MaxMind MMDB stores IPv4 addresses under ::/96 (96 leading zero bits)
            v6[12] = a;
            v6[13] = b_oct;
            v6[14] = c_oct;
            v6[15] = 0;
            try b.insertPrefix(&v6, 96 + plen, data_off);
        } else {
            const v4 = [_]u8{ a, b_oct, c_oct, 0 };
            try b.insertPrefix(&v4, plen, data_off);
        }
    }

    // Insert 96 native IPv6 prefixes when ip_version == 6
    if (ip_version == 6) {
        for (0..96) |i| {
            const c = CITIES[(i + 3) % CITIES.len];
            const tenant_128: u128 = (@as(u128, rand.int(u64)) << 64) | @as(u128, i + 1000);
            const data_off = try b.addGeoRecord(
                c.iso,
                c.city,
                c.asn + 5000 + @as(u32, @intCast(i)),
                tenant_128,
                c.lat,
                c.lon,
                !c.anycast,
                &country_cache,
            );
            var v6: [16]u8 = @splat(0);
            v6[0] = 0x26;
            v6[1] = 0x06;
            v6[2] = 0x47;
            v6[3] = @intCast(i & 0xFF);
            v6[4] = @intCast((i * 13) & 0xFF);
            v6[5] = @intCast((i * 29) & 0xFF);
            try b.insertPrefix(&v6, 36 + (i % 13), data_off);
        }
    }

    return b.serialize(record_size, ip_version, "GeoIP2-Edge-Pop-City");
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var h: u64 = 0xcbf29ce484222325;
    var hits: u64 = 0;

    // Exercise ALL THREE MMDB record sizes: 24-bit (IPv4), 28-bit (IPv6), and 32-bit (IPv6)
    const configs = [_]struct { rec_bits: u16, ip_ver: u16 }{
        .{ .rec_bits = 24, .ip_ver = 4 },
        .{ .rec_bits = 28, .ip_ver = 6 },
        .{ .rec_bits = 32, .ip_ver = 6 },
    };

    for (configs) |cfg| {
        const blob = buildPopulatedDb(alloc, cfg.rec_bits, cfg.ip_ver) catch unreachable;
        const reader = decoder.MmdbReader.open(alloc, blob) catch unreachable;
        h = spec.fnvMix(h, reader.meta.node_count);
        h = spec.fnvMix(h, reader.meta.record_size);
        h = spec.fnvMix(h, reader.meta.build_epoch);

        // Query 128 matching + 32 miss IPv4 addresses
        for (0..160) |q| {
            const a: u8 = if (q < 128) @intCast(10 + ((q >> 3) & 0x3F)) else @intCast(203);
            const b_oct: u8 = @intCast((q * 19) & 0xFF);
            const c_oct: u8 = @intCast((q * 37) & 0xF0);
            const ip4 = [_]u8{ a, b_oct, c_oct, @intCast((q * 11) & 0xFF) };
            const res = reader.lookupIpv4(alloc, ip4) catch unreachable;
            if (res) |val| {
                hits += 1;
                h = spec.hashMmdbVal(h, val);
                // Verify expected country & BigInt edge_id fields decoded cleanly
                const country = val.getMapField("country") orelse unreachable;
                _ = country.getMapField("iso_code") orelse unreachable;
                const edge_id = val.getMapField("edge_id") orelse unreachable;
                switch (edge_id) {
                    .uint128 => |u| if (u == 0) unreachable,
                    else => unreachable,
                }
            }
        }

        // Query 96 IPv6 addresses on IPv6 databases
        if (cfg.ip_ver == 6) {
            for (0..96) |q| {
                var ip6: [16]u8 = @splat(0);
                ip6[0] = 0x26;
                ip6[1] = 0x06;
                ip6[2] = 0x47;
                ip6[3] = @intCast(q & 0xFF);
                ip6[4] = @intCast((q * 13) & 0xFF);
                ip6[5] = @intCast((q * 29) & 0xFF);
                ip6[15] = @intCast(q + 1);
                const res = reader.lookupIpv6(alloc, ip6) catch unreachable;
                if (res) |val| {
                    hits += 1;
                    h = spec.hashMmdbVal(h, val);
                }
            }
        }
    }

    if (hits < 450) unreachable;
    return spec.fnvMix(h, hits);
}

test "mmdb roundtrip" {
    _ = benchmark();
}
