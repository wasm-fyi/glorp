// Dense 16-state jump-table / switch state-machine dispatcher over synthetic events.

const EVENTS = 1024;

export fn benchmark() u32 {
    var src_ev: [EVENTS]u8 = undefined;
    var events: [EVENTS]u8 = undefined;

    var seed: u32 = 0xCA11_7AB1;
    for (0..EVENTS) |i| {
        seed = seed *% 1664525 +% 1013904223;
        src_ev[i] = @intCast((seed >> 24) & 15);
    }
    @memcpy(events[0..EVENTS], src_ev[0..EVENTS]);

    var state: u8 = 0;
    var acc: u32 = 0x9E37_79B9;
    var aux: u32 = 0x1357_9BDF;

    for (0..4) |pass| {
        for (0..EVENTS) |i| {
            const ev: u32 = events[i] ^ @as(u32, @intCast(pass));
            switch (state) {
                0 => { acc +%= ev *% 3; state = @intCast((ev + 1) & 15); },
                1 => { acc ^= (ev << 4) +% aux; state = @intCast((ev + 3) & 15); },
                2 => { aux +%= acc & 0xFF; state = @intCast((ev ^ 5) & 15); },
                3 => { acc = (acc << 3) | (acc >> 29); state = @intCast((ev + 7) & 15); },
                4 => { acc -%= aux ^ ev; state = @intCast((ev * 3 + 1) & 15); },
                5 => { aux = aux *% 31 +% ev; state = @intCast((ev + 2) & 15); },
                6 => { acc ^= aux >> 5; state = @intCast((ev ^ 11) & 15); },
                7 => { acc *%= (ev | 1); state = @intCast((ev + 9) & 15); },
                8 => { aux -%= acc >> 7; state = @intCast((ev + 4) & 15); },
                9 => { acc +%= aux *% 5; state = @intCast((ev ^ 13) & 15); },
                10 => { acc ^= (acc >> 11) +% ev; state = @intCast((ev + 6) & 15); },
                11 => { aux = (aux << 5) | (aux >> 27); state = @intCast((ev ^ 3) & 15); },
                12 => { acc +%= (ev *% ev) +% 17; state = @intCast((ev + 11) & 15); },
                13 => { aux ^= acc +% ev; state = @intCast((ev * 5 + 2) & 15); },
                14 => { acc -%= (ev << 2) ^ 0x5A; state = @intCast((ev + 13) & 15); },
                else => { acc = (acc *% 16777619) ^ aux ^ ev; state = @intCast((ev + 1) & 15); },
            }
        }
    }
    return acc ^ aux ^ state;
}
