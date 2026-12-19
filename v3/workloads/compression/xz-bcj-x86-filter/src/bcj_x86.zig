// XZ/LZMA2 BCJ x86 call/jump filter (E8/E9 relative <-> absolute normalization)
// Exact sliding mask state machine matching XZ Utils x86.c.

const MASK_TO_ALLOWED_STATUS = [8]bool{ true, true, true, false, true, false, false, false };
const MASK_TO_BIT_NUMBER = [8]u32{ 0, 1, 2, 2, 3, 3, 3, 3 };

inline fn testMsByte(b: u8) bool {
    return b == 0x00 or b == 0xFF;
}

pub const X86State = struct {
    prev_mask: u32 = 0,
    prev_pos: usize = @as(usize, 0) -% 5,
    now_pos: usize = 0,
};

pub fn filterX86(state: *X86State, buf: []u8, is_encoder: bool) usize {
    if (buf.len < 5) return 0;

    var prev_mask = state.prev_mask;
    var prev_pos = state.prev_pos;
    const now_pos = state.now_pos;

    const limit = buf.len - 5;
    var buffer_pos: usize = 0;

    while (buffer_pos <= limit) {
        const opcode = buf[buffer_pos];
        if (opcode != 0xE8 and opcode != 0xE9) {
            buffer_pos += 1;
            continue;
        }

        const offset = (now_pos +% buffer_pos) -% prev_pos;
        prev_pos = now_pos +% buffer_pos;

        if (offset > 5) {
            prev_mask = 0;
        } else {
            var i: usize = 0;
            while (i < offset) : (i += 1) {
                prev_mask &= 0x77;
                prev_mask <<= 1;
            }
        }

        var b: u8 = buf[buffer_pos + 4];
        if (testMsByte(b) and
            MASK_TO_ALLOWED_STATUS[(prev_mask >> 1) & 0x7] and
            (prev_mask >> 1) < 0x10)
        {
            var src: u32 = (@as(u32, b) << 24) |
                (@as(u32, buf[buffer_pos + 3]) << 16) |
                (@as(u32, buf[buffer_pos + 2]) << 8) |
                @as(u32, buf[buffer_pos + 1]);

            var dest: u32 = undefined;
            while (true) {
                const pc: u32 = @truncate(now_pos +% buffer_pos +% 5);
                if (is_encoder) {
                    dest = src +% pc;
                } else {
                    dest = src -% pc;
                }

                if (prev_mask == 0) break;

                const i = MASK_TO_BIT_NUMBER[prev_mask >> 1];
                const shift: u5 = @intCast(24 - i * 8);
                b = @truncate(dest >> shift);
                if (!testMsByte(b)) break;
                src = dest ^ ((@as(u32, 1) << @intCast(32 - i * 8)) -% 1);
            }

            buf[buffer_pos + 4] = ~(@as(u8, @truncate((dest >> 24) & 1)) -% 1);
            buf[buffer_pos + 3] = @truncate(dest >> 16);
            buf[buffer_pos + 2] = @truncate(dest >> 8);
            buf[buffer_pos + 1] = @truncate(dest);
            buffer_pos += 5;
            prev_mask = 0;
        } else {
            buffer_pos += 1;
            prev_mask |= 1;
            if (testMsByte(b)) {
                prev_mask |= 0x10;
            }
        }
    }

    const remaining = now_pos +% buffer_pos -% prev_pos;
    if (remaining > 5) {
        prev_mask = 0;
    } else {
        var i: usize = 0;
        while (i < remaining) : (i += 1) {
            prev_mask &= 0x77;
            prev_mask <<= 1;
        }
    }

    state.prev_mask = prev_mask;
    state.prev_pos = prev_pos;
    state.now_pos = now_pos +% buffer_pos;
    return buffer_pos;
}
