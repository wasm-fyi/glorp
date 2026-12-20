const std = @import("std");

pub const MAX_CLASSES: usize = 96;
const Vec16u8 = @Vector(16, u8);

pub const ByteClasses = struct {
    byte_to_class: [256]u8,
    num_classes: usize,
    case_insensitive: bool,
    // Bytes not appearing in any pattern map to class 0; root_can_start marks
    // classes that have a non-zero transition out of state 0.
    root_start_bytes: [256]u8,

    pub inline fn foldByte(b: u8, case_insensitive: bool) u8 {
        if (case_insensitive and b >= 'A' and b <= 'Z') {
            return b + 32;
        }
        return b;
    }

    pub fn build(patterns: []const []const u8, case_insensitive: bool) ByteClasses {
        var used: [256]bool = @splat(false);
        var starts: [256]bool = @splat(false);
        for (patterns) |pat| {
            if (pat.len == 0) continue;
            starts[foldByte(pat[0], case_insensitive)] = true;
            for (pat) |ch| {
                used[foldByte(ch, case_insensitive)] = true;
            }
        }

        var bc = ByteClasses{
            .byte_to_class = @splat(0),
            .num_classes = 1, // class 0 = dead/unused bytes
            .case_insensitive = case_insensitive,
            .root_start_bytes = @splat(0),
        };

        for (0..256) |b| {
            const fb = foldByte(@intCast(b), case_insensitive);
            if (used[fb]) {
                if (bc.byte_to_class[fb] == 0) {
                    if (bc.num_classes < MAX_CLASSES) {
                        bc.byte_to_class[fb] = @intCast(bc.num_classes);
                        bc.num_classes += 1;
                    } else {
                        // Coalesce rare tail bytes into last class if alphabet > MAX_CLASSES-1
                        bc.byte_to_class[fb] = @intCast(MAX_CLASSES - 1);
                    }
                }
                bc.byte_to_class[b] = bc.byte_to_class[fb];
            }
            if (starts[fb]) {
                bc.root_start_bytes[b] = 1;
            }
        }

        return bc;
    }

    /// SIMD128 fast-skip from state 0 over spans of common delimiter/whitespace bytes
    /// (' ', '\n', '\r', '\t') when none of them appear in the pattern start set.
    pub fn simdSkipSpaces(self: *const ByteClasses, text: []const u8, start_pos: usize) usize {
        if (self.root_start_bytes[' '] != 0 or
            self.root_start_bytes['\n'] != 0 or
            self.root_start_bytes['\r'] != 0 or
            self.root_start_bytes['\t'] != 0)
        {
            return start_pos;
        }
        var pos = start_pos;
        const v_sp: Vec16u8 = @splat(' ');
        const v_nl: Vec16u8 = @splat('\n');
        const v_cr: Vec16u8 = @splat('\r');
        const v_tb: Vec16u8 = @splat('\t');
        while (pos + 16 <= text.len) {
            const chunk: Vec16u8 = text[pos..][0..16].*;
            const is_sp = chunk == v_sp;
            const is_nl = chunk == v_nl;
            const is_cr = chunk == v_cr;
            const is_tb = chunk == v_tb;
            const is_ws = @select(bool, is_sp, is_sp, @select(bool, is_nl, is_nl, @select(bool, is_cr, is_cr, is_tb)));
            if (!@reduce(.And, is_ws)) {
                break;
            }
            pos += 16;
        }
        return pos;
    }
};
