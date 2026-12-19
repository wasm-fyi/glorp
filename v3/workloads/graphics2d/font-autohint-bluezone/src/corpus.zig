const types = @import("types.zig");
const GlyphOutline = types.GlyphOutline;
const GlyphPoint = types.GlyphPoint;

fn addRectContour(g: *GlyphOutline, x0: f32, y0: f32, x1: f32, y1: f32) void {
    const pts = [_][2]f32{ .{ x0, y0 }, .{ x1, y0 }, .{ x1, y1 }, .{ x0, y1 } };
    for (pts) |p| {
        g.pts[g.n_pts] = GlyphPoint{ .ox = p[0], .oy = p[1], .fx = 0, .fy = 0, .on_curve = true, .touched_x = false, .touched_y = false };
        g.n_pts += 1;
    }
    g.contour_ends[g.n_contours] = g.n_pts;
    g.n_contours += 1;
}

fn addOvalContour(g: *GlyphOutline, cx: f32, cy: f32, rx: f32, ry: f32, cw: bool) void {
    const k: f32 = 0.55;
    const pts_ccw = [_][3]f32{
        .{ cx + rx, cy, 1 },
        .{ cx + rx, cy + ry * k, 0 },
        .{ cx + rx * k, cy + ry, 0 },
        .{ cx, cy + ry, 1 },
        .{ cx - rx * k, cy + ry, 0 },
        .{ cx - rx, cy + ry * k, 0 },
        .{ cx - rx, cy, 1 },
        .{ cx - rx, cy - ry * k, 0 },
        .{ cx - rx * k, cy - ry, 0 },
        .{ cx, cy - ry, 1 },
        .{ cx + rx * k, cy - ry, 0 },
        .{ cx + rx, cy - ry * k, 0 },
    };
    if (!cw) {
        for (pts_ccw) |p| {
            g.pts[g.n_pts] = .{ .ox = p[0], .oy = p[1], .fx = 0, .fy = 0, .on_curve = p[2] > 0.5, .touched_x = false, .touched_y = false };
            g.n_pts += 1;
        }
    } else {
        var i: usize = pts_ccw.len;
        while (i > 0) {
            i -= 1;
            const p = pts_ccw[i];
            g.pts[g.n_pts] = .{ .ox = p[0], .oy = p[1], .fx = 0, .fy = 0, .on_curve = p[2] > 0.5, .touched_x = false, .touched_y = false };
            g.n_pts += 1;
        }
    }
    g.contour_ends[g.n_contours] = g.n_pts;
    g.n_contours += 1;
}

fn emptyGlyph(cp: u8) GlyphOutline {
    return GlyphOutline{
        .codepoint = cp,
        .pts = undefined,
        .n_pts = 0,
        .contour_ends = @splat(0),
        .n_contours = 0,
    };
}

pub fn buildLatinCorpus(out: *[12]GlyphOutline) void {
    // 0: 'H' (cap flat 720, baseline 0)
    var gH = emptyGlyph('H');
    addRectContour(&gH, 80, 0, 160, 720);
    addRectContour(&gH, 480, 0, 560, 720);
    addRectContour(&gH, 160, 330, 480, 398);
    out[0] = gH;

    // 1: 'O' (cap overshoot 734, baseline overshoot -14)
    var gO = emptyGlyph('O');
    addOvalContour(&gO, 340, 360, 290, 374, false);
    addOvalContour(&gO, 340, 360, 210, 304, true);
    out[1] = gO;

    // 2: 'E' (cap flat 720, baseline 0)
    var gE = emptyGlyph('E');
    addRectContour(&gE, 85, 0, 165, 720);
    addRectContour(&gE, 165, 650, 510, 720);
    addRectContour(&gE, 165, 332, 460, 398);
    addRectContour(&gE, 165, 0, 520, 70);
    out[2] = gE;

    // 3: 'T'
    var gT = emptyGlyph('T');
    addRectContour(&gT, 270, 0, 350, 650);
    addRectContour(&gT, 40, 650, 580, 720);
    out[3] = gT;

    // 4: 'x' (x-height 530, baseline 0)
    var gx = emptyGlyph('x');
    addRectContour(&gx, 80, 0, 156, 530);
    addRectContour(&gx, 360, 0, 436, 530);
    addRectContour(&gx, 156, 230, 360, 298);
    out[4] = gx;

    // 5: 'o' (x-height overshoot 542, baseline overshoot -12)
    var go = emptyGlyph('o');
    addOvalContour(&go, 290, 265, 240, 277, false);
    addOvalContour(&go, 290, 265, 164, 209, true);
    out[5] = go;

    // 6: 'n'
    var gn = emptyGlyph('n');
    addRectContour(&gn, 76, 0, 152, 530);
    addRectContour(&gn, 392, 0, 468, 465);
    addRectContour(&gn, 152, 462, 430, 530);
    out[6] = gn;

    // 7: 'm'
    var gm = emptyGlyph('m');
    addRectContour(&gm, 70, 0, 144, 530);
    addRectContour(&gm, 330, 0, 404, 465);
    addRectContour(&gm, 590, 0, 664, 465);
    addRectContour(&gm, 144, 462, 628, 530);
    out[7] = gm;

    // 8: 'd' (ascender 750, bowl baseline -12)
    var gd = emptyGlyph('d');
    addRectContour(&gd, 440, 0, 518, 750);
    addOvalContour(&gd, 270, 265, 210, 277, false);
    addOvalContour(&gd, 270, 265, 134, 209, true);
    out[8] = gd;

    // 9: 'p' (descender -215, bowl x-height 542)
    var gp = emptyGlyph('p');
    addRectContour(&gp, 78, -215, 156, 530);
    addOvalContour(&gp, 310, 265, 210, 277, false);
    addOvalContour(&gp, 310, 265, 134, 209, true);
    out[9] = gp;

    // 10: 'e'
    var ge = emptyGlyph('e');
    addOvalContour(&ge, 285, 265, 232, 277, false);
    addOvalContour(&ge, 285, 265, 156, 209, true);
    addRectContour(&ge, 128, 240, 442, 304);
    out[10] = ge;

    // 11: 'S'
    var gS = emptyGlyph('S');
    addOvalContour(&gS, 280, 540, 210, 194, false);
    addOvalContour(&gS, 280, 180, 220, 194, false);
    out[11] = gS;
}
