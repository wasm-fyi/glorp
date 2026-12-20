const std = @import("std");

pub const MB_SIZE: i32 = 16;
pub const SEARCH_RANGE: i32 = 16;
pub const EARLY_EXIT_ZERO_SAD: u32 = 192;

pub const MotionVector = struct {
    dx: i16,
    dy: i16,
};

pub const SearchResult = struct {
    mv: MotionVector,
    sad: u32,
    candidates_checked: u32,
    half_pel_dx: i8,
    half_pel_dy: i8,
    half_pel_sad: u32,
};

/// 6 outer vertices of the HEXBS large hexagon around (0, 0), ordered cyclically.
/// Opposite/adjacent transitions determine which 3 new points need evaluation.
pub const HEX_OFFSETS = [6]MotionVector{
    .{ .dx = 2, .dy = 0 },   // 0: E
    .{ .dx = 1, .dy = 2 },   // 1: SE
    .{ .dx = -1, .dy = 2 },  // 2: SW
    .{ .dx = -2, .dy = 0 },  // 3: W
    .{ .dx = -1, .dy = -2 }, // 4: NW
    .{ .dx = 1, .dy = -2 },  // 5: NE
};

/// 4-point small diamond inner refinement stencil.
pub const DIAMOND_OFFSETS = [4]MotionVector{
    .{ .dx = 1, .dy = 0 },
    .{ .dx = -1, .dy = 0 },
    .{ .dx = 0, .dy = 1 },
    .{ .dx = 0, .dy = -1 },
};

/// 8 half-pel fractional offsets (in units of 1/2 pixel: -1, 0, +1).
pub const HALF_PEL_OFFSETS = [8][2]i8{
    .{ -1, -1 }, .{ 0, -1 }, .{ 1, -1 },
    .{ -1, 0 },              .{ 1, 0 },
    .{ -1, 1 },  .{ 0, 1 },  .{ 1, 1 },
};

inline fn clampCoord(v: i32, lo: i32, hi: i32) i32 {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

/// 16x16 macroblock SAD with row-wise early-exit threshold pruning.
pub fn sad16x16EarlyExit(
    curr: []const u8,
    ref: []const u8,
    width: i32,
    height: i32,
    bx: i32,
    by: i32,
    mv_x: i32,
    mv_y: i32,
    best_sad: u32,
) u32 {
    const w_usize: usize = @intCast(width);
    const rx0 = clampCoord(bx + mv_x, 0, width - MB_SIZE);
    const ry0 = clampCoord(by + mv_y, 0, height - MB_SIZE);

    var sad: u32 = 0;
    var row: i32 = 0;
    while (row < MB_SIZE) : (row += 1) {
        const c_off: usize = @intCast((by + row) * width + bx);
        const r_off: usize = @intCast((ry0 + row) * width + rx0);
        const c_row = curr[c_off .. c_off + @as(usize, @intCast(MB_SIZE))];
        const r_row = ref[r_off .. r_off + @as(usize, @intCast(MB_SIZE))];
        var col: usize = 0;
        while (col < 16) : (col += 1) {
            const c_val: i32 = c_row[col];
            const r_val: i32 = r_row[col];
            const d: u32 = @intCast(if (c_val >= r_val) c_val - r_val else r_val - c_val);
            sad += d;
        }
        if (sad >= best_sad) {
            return sad;
        }
    }
    _ = w_usize;
    return sad;
}

/// Bilinear half-pel SAD at integer MV + (hx, hy) in {-1, 0, +1} half-pixels.
pub fn halfPelSad16x16(
    curr: []const u8,
    ref: []const u8,
    width: i32,
    height: i32,
    bx: i32,
    by: i32,
    mv_x: i32,
    mv_y: i32,
    hx: i8,
    hy: i8,
    best_sad: u32,
) u32 {
    const base_x = bx + mv_x;
    const base_y = by + mv_y;
    const x0 = if (hx < 0) base_x - 1 else base_x;
    const y0 = if (hy < 0) base_y - 1 else base_y;
    const use_hx = hx != 0;
    const use_hy = hy != 0;

    var sad: u32 = 0;
    var row: i32 = 0;
    while (row < MB_SIZE) : (row += 1) {
        const cy: usize = @intCast(by + row);
        const ry0 = clampCoord(y0 + row, 0, height - 1);
        const ry1 = if (use_hy) clampCoord(y0 + row + 1, 0, height - 1) else ry0;

        const c_row_off = cy * @as(usize, @intCast(width)) + @as(usize, @intCast(bx));
        const r_row0_off: usize = @intCast(ry0 * width);
        const r_row1_off: usize = @intCast(ry1 * width);

        var col: i32 = 0;
        while (col < MB_SIZE) : (col += 1) {
            const rx0: usize = @intCast(clampCoord(x0 + col, 0, width - 1));
            const rx1: usize = if (use_hx) @intCast(clampCoord(x0 + col + 1, 0, width - 1)) else rx0;

            const pred: u32 = if (!use_hx and !use_hy)
                ref[r_row0_off + rx0]
            else if (use_hx and !use_hy)
                (@as(u32, ref[r_row0_off + rx0]) + @as(u32, ref[r_row0_off + rx1]) + 1) >> 1
            else if (!use_hx and use_hy)
                (@as(u32, ref[r_row0_off + rx0]) + @as(u32, ref[r_row1_off + rx0]) + 1) >> 1
            else
                (@as(u32, ref[r_row0_off + rx0]) + @as(u32, ref[r_row0_off + rx1]) +
                    @as(u32, ref[r_row1_off + rx0]) + @as(u32, ref[r_row1_off + rx1]) + 2) >> 2;

            const cv: u32 = curr[c_row_off + @as(usize, @intCast(col))];
            sad += if (cv >= pred) cv - pred else pred - cv;
        }
        if (sad >= best_sad) return sad;
    }
    return sad;
}

/// Median-of-3 predictor component.
fn median3(a: i16, b: i16, c: i16) i16 {
    if ((a >= b and a <= c) or (a <= b and a >= c)) return a;
    if ((b >= a and b <= c) or (b <= a and b >= c)) return b;
    return c;
}

pub fn predictMvMedian(
    mvs: []const MotionVector,
    mb_cols: usize,
    mb_x: usize,
    mb_y: usize,
) MotionVector {
    const left = if (mb_x > 0) mvs[mb_y * mb_cols + (mb_x - 1)] else MotionVector{ .dx = 0, .dy = 0 };
    const top = if (mb_y > 0) mvs[(mb_y - 1) * mb_cols + mb_x] else MotionVector{ .dx = 0, .dy = 0 };
    const top_right = if (mb_y > 0 and mb_x + 1 < mb_cols)
        mvs[(mb_y - 1) * mb_cols + (mb_x + 1)]
    else if (mb_y > 0 and mb_x > 0)
        mvs[(mb_y - 1) * mb_cols + (mb_x - 1)]
    else
        MotionVector{ .dx = 0, .dy = 0 };

    return .{
        .dx = median3(left.dx, top.dx, top_right.dx),
        .dy = median3(left.dy, top.dy, top_right.dy),
    };
}

/// Run HEXBS hexagonal motion search for a single 16x16 macroblock.
pub fn hexbsSearchMacroblock(
    curr: []const u8,
    ref: []const u8,
    width: i32,
    height: i32,
    bx: i32,
    by: i32,
    mvp: MotionVector,
) SearchResult {
    const min_mv_x = @max(-SEARCH_RANGE, -bx);
    const max_mv_x = @min(SEARCH_RANGE, width - MB_SIZE - bx);
    const min_mv_y = @max(-SEARCH_RANGE, -by);
    const max_mv_y = @min(SEARCH_RANGE, height - MB_SIZE - by);

    var checked: u32 = 0;

    // 1. Check (0, 0) first for stationary-block early termination
    var best_x: i32 = 0;
    var best_y: i32 = 0;
    var best_sad = sad16x16EarlyExit(curr, ref, width, height, bx, by, 0, 0, 0xFFFF_FFFF);
    checked += 1;

    if (best_sad <= EARLY_EXIT_ZERO_SAD) {
        return .{
            .mv = .{ .dx = 0, .dy = 0 },
            .sad = best_sad,
            .candidates_checked = checked,
            .half_pel_dx = 0,
            .half_pel_dy = 0,
            .half_pel_sad = best_sad,
        };
    }

    // 2. Check spatial median MVP candidate
    const px = clampCoord(mvp.dx, min_mv_x, max_mv_x);
    const py = clampCoord(mvp.dy, min_mv_y, max_mv_y);
    if (px != 0 or py != 0) {
        const psad = sad16x16EarlyExit(curr, ref, width, height, bx, by, px, py, best_sad);
        checked += 1;
        if (psad < best_sad) {
            best_sad = psad;
            best_x = px;
            best_y = py;
        }
    }

    // 3. Initial 6-point hexagon around starting center
    var cx = best_x;
    var cy = best_y;
    var best_dir: i32 = -1;

    for (HEX_OFFSETS, 0..) |off, dir| {
        const nx = cx + off.dx;
        const ny = cy + off.dy;
        if (nx < min_mv_x or nx > max_mv_x or ny < min_mv_y or ny > max_mv_y) continue;
        const s = sad16x16EarlyExit(curr, ref, width, height, bx, by, nx, ny, best_sad);
        checked += 1;
        if (s < best_sad) {
            best_sad = s;
            best_x = nx;
            best_y = ny;
            best_dir = @intCast(dir);
        }
    }

    // 4. Directional hexagon reuse loop: only evaluate the 3 newly uncovered points
    var iter: u32 = 0;
    while (best_dir >= 0 and iter < 16) : (iter += 1) {
        cx = best_x;
        cy = best_y;
        const prev_dir: usize = @intCast(best_dir);
        best_dir = -1;

        const reuse_dirs = [3]usize{
            (prev_dir + 5) % 6,
            prev_dir,
            (prev_dir + 1) % 6,
        };

        for (reuse_dirs) |dir| {
            const off = HEX_OFFSETS[dir];
            const nx = cx + off.dx;
            const ny = cy + off.dy;
            if (nx < min_mv_x or nx > max_mv_x or ny < min_mv_y or ny > max_mv_y) continue;
            const s = sad16x16EarlyExit(curr, ref, width, height, bx, by, nx, ny, best_sad);
            checked += 1;
            if (s < best_sad) {
                best_sad = s;
                best_x = nx;
                best_y = ny;
                best_dir = @intCast(dir);
            }
        }
    }

    // 5. Small-diamond 4-point inner refinement around converged hexagon center
    cx = best_x;
    cy = best_y;
    for (DIAMOND_OFFSETS) |off| {
        const nx = cx + off.dx;
        const ny = cy + off.dy;
        if (nx < min_mv_x or nx > max_mv_x or ny < min_mv_y or ny > max_mv_y) continue;
        const s = sad16x16EarlyExit(curr, ref, width, height, bx, by, nx, ny, best_sad);
        checked += 1;
        if (s < best_sad) {
            best_sad = s;
            best_x = nx;
            best_y = ny;
        }
    }

    // 6. Half-pel refinement around best integer MV
    var best_hx: i8 = 0;
    var best_hy: i8 = 0;
    var best_hp_sad = best_sad;
    for (HALF_PEL_OFFSETS) |hp| {
        const s = halfPelSad16x16(curr, ref, width, height, bx, by, best_x, best_y, hp[0], hp[1], best_hp_sad);
        if (s < best_hp_sad) {
            best_hp_sad = s;
            best_hx = hp[0];
            best_hy = hp[1];
        }
    }

    return .{
        .mv = .{ .dx = @intCast(best_x), .dy = @intCast(best_y) },
        .sad = best_sad,
        .candidates_checked = checked,
        .half_pel_dx = best_hx,
        .half_pel_dy = best_hy,
        .half_pel_sad = best_hp_sad,
    };
}
