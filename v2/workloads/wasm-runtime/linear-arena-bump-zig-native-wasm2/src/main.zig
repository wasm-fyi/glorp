// Fixed-size linear bump arena allocator with alignment padding and bulk reset cycles.

const ARENA_SIZE = 4096;

const Arena = struct {
    buf: [ARENA_SIZE]u8,
    offset: usize,
    resets: u32,

    fn alloc(self: *Arena, size: usize, align_pow2: usize) ?usize {
        const mask = align_pow2 - 1;
        const aligned = (self.offset + mask) & ~mask;
        if (aligned + size > ARENA_SIZE) return null;
        self.offset = aligned + size;
        return aligned;
    }

    fn reset(self: *Arena) void {
        self.offset = 0;
        self.resets +%= 1;
    }
};

var g_arena: Arena = undefined;

export fn benchmark() u32 {
    g_arena.offset = 0;
    g_arena.resets = 0;
    for (0..ARENA_SIZE) |i| g_arena.buf[i] = 0;

    var payload: [128]u8 = undefined;
    var seed: u32 = 0xA4E4_AB00;
    var hash: u32 = 0x811C_9DC5;
    var allocs: u32 = 0;
    var pad_bytes: u32 = 0;

    for (0..320) |i| {
        seed = seed *% 1664525 +% 1013904223;
        const size: usize = 13 + ((seed >> 16) & 111); // 13..124 bytes
        const align_shift: u5 = @intCast((seed >> 24) & 3); // 1, 2, 4, 8
        const align_val: usize = @as(usize, 1) << align_shift;

        for (0..size) |k| {
            payload[k] = @intCast(((seed >> 8) +% @as(u32, @intCast(k * 13 + i))) & 0xFF);
        }

        const prev_off = g_arena.offset;
        var ptr = g_arena.alloc(size, align_val);
        if (ptr == null) {
            // Hash arena contents before bulk reset
            var k: usize = 0;
            while (k < g_arena.offset) : (k += 17) {
                hash = (hash *% 16777619) ^ g_arena.buf[k];
            }
            g_arena.reset();
            ptr = g_arena.alloc(size, align_val);
        }

        if (ptr) |off| {
            if (off >= prev_off) pad_bytes +%= @intCast(off - prev_off);
            @memcpy(g_arena.buf[off .. off + size], payload[0..size]);
            allocs +%= 1;
            hash = (hash *% 31) ^ g_arena.buf[off] ^ g_arena.buf[off + size - 1];
        }
    }

    return hash ^ (allocs << 12) ^ (g_arena.resets << 4) ^ pad_bytes;
}
