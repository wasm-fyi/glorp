const std = @import("std");

/// Reflected Castagnoli polynomial (x^32 + x^28 + x^27 + ... + 1)
pub const CRC32C_POLY_REFLECTED: u32 = 0x82F63B78;

/// Reflected ECMA-182 polynomial (x^64 + x^62 + x^57 + ... + 1)
pub const CRC64_ECMA_POLY_REFLECTED: u64 = 0xC96C5795D7870F42;

fn buildCrc32cTables() [8][256]u32 {
    @setEvalBranchQuota(50000);
    var tables: [8][256]u32 = undefined;
    for (0..256) |i| {
        var c: u32 = @intCast(i);
        for (0..8) |_| {
            c = if ((c & 1) != 0) (c >> 1) ^ CRC32C_POLY_REFLECTED else (c >> 1);
        }
        tables[0][i] = c;
    }
    for (1..8) |t| {
        for (0..256) |i| {
            const prev = tables[t - 1][i];
            tables[t][i] = (prev >> 8) ^ tables[0][prev & 0xFF];
        }
    }
    return tables;
}

fn buildCrc64Tables() [8][256]u64 {
    @setEvalBranchQuota(50000);
    var tables: [8][256]u64 = undefined;
    for (0..256) |i| {
        var c: u64 = @intCast(i);
        for (0..8) |_| {
            c = if ((c & 1) != 0) (c >> 1) ^ CRC64_ECMA_POLY_REFLECTED else (c >> 1);
        }
        tables[0][i] = c;
    }
    for (1..8) |t| {
        for (0..256) |i| {
            const prev = tables[t - 1][i];
            tables[t][i] = (prev >> 8) ^ tables[0][prev & 0xFF];
        }
    }
    return tables;
}

pub const CRC32C_TABLES: [8][256]u32 = buildCrc32cTables();
pub const CRC64_TABLES: [8][256]u64 = buildCrc64Tables();

pub fn crc32cUpdate(seed: u32, data: []const u8) u32 {
    var crc: u32 = ~seed;
    var i: usize = 0;

    // Align to 4-byte boundary first
    while (i < data.len and ((@intFromPtr(data.ptr) + i) & 3) != 0) : (i += 1) {
        crc = (crc >> 8) ^ CRC32C_TABLES[0][(crc ^ data[i]) & 0xFF];
    }

    // Slicing-by-8 main loop
    while (i + 8 <= data.len) : (i += 8) {
        const lo = std.mem.readInt(u32, data[i..][0..4], .little);
        const hi = std.mem.readInt(u32, data[i + 4 ..][0..4], .little);
        const one = crc ^ lo;
        crc = CRC32C_TABLES[7][one & 0xFF] ^
            CRC32C_TABLES[6][(one >> 8) & 0xFF] ^
            CRC32C_TABLES[5][(one >> 16) & 0xFF] ^
            CRC32C_TABLES[4][(one >> 24) & 0xFF] ^
            CRC32C_TABLES[3][hi & 0xFF] ^
            CRC32C_TABLES[2][(hi >> 8) & 0xFF] ^
            CRC32C_TABLES[1][(hi >> 16) & 0xFF] ^
            CRC32C_TABLES[0][(hi >> 24) & 0xFF];
    }

    while (i < data.len) : (i += 1) {
        crc = (crc >> 8) ^ CRC32C_TABLES[0][(crc ^ data[i]) & 0xFF];
    }

    return ~crc;
}

pub fn crc64EcmaUpdate(seed: u64, data: []const u8) u64 {
    var crc: u64 = ~seed;
    var i: usize = 0;

    while (i + 8 <= data.len) : (i += 8) {
        const word = std.mem.readInt(u64, data[i..][0..8], .little);
        const x = crc ^ word;
        crc = CRC64_TABLES[7][@as(u8, @truncate(x))] ^
            CRC64_TABLES[6][@as(u8, @truncate(x >> 8))] ^
            CRC64_TABLES[5][@as(u8, @truncate(x >> 16))] ^
            CRC64_TABLES[4][@as(u8, @truncate(x >> 24))] ^
            CRC64_TABLES[3][@as(u8, @truncate(x >> 32))] ^
            CRC64_TABLES[2][@as(u8, @truncate(x >> 40))] ^
            CRC64_TABLES[1][@as(u8, @truncate(x >> 48))] ^
            CRC64_TABLES[0][@as(u8, @truncate(x >> 56))];
    }

    while (i < data.len) : (i += 1) {
        crc = (crc >> 8) ^ CRC64_TABLES[0][@as(u8, @truncate(crc)) ^ data[i]];
    }

    return ~crc;
}
