// 16-bit SNMP-style monotonic counter rollover unwrapping and throughput aggregation.

const CHANNELS = 32;
const SAMPLES = 256;

export fn benchmark() u32 {
    var prev16: [CHANNELS]u16 = undefined;
    var total64: [CHANNELS]u32 = undefined;
    var rates: [CHANNELS]u32 = undefined;
    var rates_copy: [CHANNELS]u32 = undefined;

    for (0..CHANNELS) |c| {
        prev16[c] = @intCast((c * 2137) & 0xFFFF);
        total64[c] = 0;
        rates[c] = 0;
    }

    var seed: u32 = 0x5AA9_1616;
    var rollovers: u32 = 0;

    for (0..SAMPLES) |t| {
        const dt: u32 = 4 +% (@as(u32, @intCast(t)) & 3); // 4..7 sec interval
        for (0..CHANNELS) |c| {
            seed = seed *% 1664525 +% 1013904223;
            const delta_bytes: u16 = @intCast(800 + ((seed >> 16) & 8191));
            const next16: u16 = prev16[c] +% delta_bytes;

            // Unwrap 16-bit counter wraparound
            const diff: u32 = if (next16 >= prev16[c])
                @as(u32, next16 - prev16[c])
            else blk: {
                rollovers +%= 1;
                break :blk (@as(u32, 65536) -% @as(u32, prev16[c])) +% @as(u32, next16);
            };

            prev16[c] = next16;
            total64[c] +%= diff;
            const inst_rate = diff / dt;
            // EWMA throughput rate (alpha = 1/4)
            rates[c] = (rates[c] *% 3 +% inst_rate) >> 2;
        }
    }

    @memcpy(rates_copy[0..CHANNELS], rates[0..CHANNELS]);
    var hash: u32 = rollovers *% 0x9E37_79B9;
    for (0..CHANNELS) |c| {
        hash = (hash *% 16777619) ^ rates_copy[c] ^ total64[c];
    }
    return hash;
}
