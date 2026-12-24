const ALPHA: usize = 32; // 0..30 glyphs, 31 = space
const RUN_LEN: usize = 512;

var advance: [ALPHA]i32 = undefined;
var ascent: [ALPHA]i32 = undefined;
var descent: [ALPHA]i32 = undefined;
var kern_table: [ALPHA * ALPHA]i8 = undefined;
var glyph_run: [RUN_LEN]u8 = undefined;
var run_copy: [RUN_LEN]u8 = undefined;

export fn benchmark() u32 {
    for (0..ALPHA) |g| {
        advance[g] = @intCast(600 + ((g * 137) % 500));
        ascent[g] = @intCast(700 + ((g * 53) % 250));
        descent[g] = @intCast(120 + ((g * 29) % 150));
        for (0..ALPHA) |h| {
            const k: i32 = @as(i32, @intCast(((g * 17 + h * 31) % 17))) - 10;
            kern_table[g * ALPHA + h] = if (g == 31 or h == 31) 0 else @intCast(k * 8);
        }
    }
    advance[31] = 420; // space width

    var rng: u32 = 0x24681357;
    for (0..RUN_LEN) |i| {
        rng = rng *% 1664525 +% 1013904223;
        // Insert spaces roughly every 6-8 glyphs for word wrapping.
        glyph_run[i] = if (((rng >> 24) & 7) == 0) 31 else @intCast((rng >> 16) % 31);
    }

    @memcpy(run_copy[0..RUN_LEN], glyph_run[0..RUN_LEN]);

    const max_line_w: i32 = 18000;
    var acc: u32 = 0x811c9dc5;
    var total_lines: u32 = 0;

    // Lay out the glyph run across 8 different line-width budgets.
    for (0..8) |pass| {
        const limit = max_line_w - @as(i32, @intCast(pass * 1400));
        var pen_x: i32 = 0;
        var pen_y: i32 = 0;
        var line_asc: i32 = 0;
        var line_desc: i32 = 0;
        var prev_g: usize = 31;
        var lines: u32 = 1;

        for (0..RUN_LEN) |i| {
            const g: usize = run_copy[i];
            const k: i32 = kern_table[prev_g * ALPHA + g];
            const adv = advance[g] + k;

            if (pen_x + adv > limit and pen_x > 0) {
                pen_y += line_asc + line_desc + 180;
                pen_x = 0;
                line_asc = 0;
                line_desc = 0;
                lines += 1;
                prev_g = 31;
            }

            pen_x += adv;
            if (ascent[g] > line_asc) line_asc = ascent[g];
            if (descent[g] > line_desc) line_desc = descent[g];
            prev_g = g;
            acc = (acc *% 31) ^ @as(u32, @bitCast(pen_x +% pen_y));
        }
        total_lines +%= lines;
    }

    return acc ^ (total_lines *% 2654435761);
}
