module font_data;

import sfnt;
import glyf;

const uint MAX_FONT_BYTES = 8192;
const uint MAX_GLYF_BYTES = 4096;

struct SfntBuilder {
    char[MAX_FONT_BYTES] buf;
    uint pos;
}

struct GlyfWriter {
    char[MAX_GLYF_BYTES] buf;
    uint pos;
    uint[16] offsets;
    ushort glyph_count;
}

fn void put_u8(char* b, uint* p, char v) {
    b[(*p)++] = v;
}

fn void put_u16(char* b, uint* p, ushort v) {
    b[(*p)++] = (char)((v >> 8) & 0xFF);
    b[(*p)++] = (char)(v & 0xFF);
}

fn void put_i16(char* b, uint* p, short v) {
    put_u16(b, p, (ushort)v);
}

fn void put_u32(char* b, uint* p, uint v) {
    b[(*p)++] = (char)((v >> 24) & 0xFF);
    b[(*p)++] = (char)((v >> 16) & 0xFF);
    b[(*p)++] = (char)((v >> 8) & 0xFF);
    b[(*p)++] = (char)(v & 0xFF);
}

struct RawPt {
    int x;
    int y;
    bool on_curve;
}

fn void encode_simple_glyph(
    GlyfWriter* gw,
    ushort* end_pts,
    ushort n_contours,
    RawPt* pts,
    ushort n_pts,
    short xmin,
    short ymin,
    short xmax,
    short ymax,
    bool use_repeat_hint
) {
    gw.offsets[gw.glyph_count++] = gw.pos;
    if (n_contours == 0) {
        return;
    }

    char* b = &gw.buf[0];
    uint* p = &gw.pos;

    put_i16(b, p, (short)n_contours);
    put_i16(b, p, xmin);
    put_i16(b, p, ymin);
    put_i16(b, p, xmax);
    put_i16(b, p, ymax);

    for (ushort c = 0; c < n_contours; c++) {
        put_u16(b, p, end_pts[c]);
    }

    // Include 2 bytes of dummy hinting instructions on some glyphs to exercise instruction skipping
    if (use_repeat_hint) {
        put_u16(b, p, 2);
        put_u8(b, p, 0x00); // SVTCA[0]
        put_u8(b, p, 0x2F); // NOP-ish
    } else {
        put_u16(b, p, 0);
    }

    // Compute per-point flags & deltas
    char[64] flags;
    int[64] dxs;
    int[64] dys;
    int prev_x = 0;
    int prev_y = 0;

    for (ushort i = 0; i < n_pts; i++) {
        int dx = pts[i].x - prev_x;
        int dy = pts[i].y - prev_y;
        prev_x = pts[i].x;
        prev_y = pts[i].y;
        dxs[i] = dx;
        dys[i] = dy;

        char f = pts[i].on_curve ? glyf::FLAG_ON_CURVE : 0;
        if (dx == 0) {
            f |= glyf::FLAG_X_SAME;
        } else if (dx >= -255 && dx <= 255) {
            f |= glyf::FLAG_X_SHORT;
            if (dx > 0) f |= glyf::FLAG_X_SAME;
        }
        if (dy == 0) {
            f |= glyf::FLAG_Y_SAME;
        } else if (dy >= -255 && dy <= 255) {
            f |= glyf::FLAG_Y_SHORT;
            if (dy > 0) f |= glyf::FLAG_Y_SAME;
        }
        flags[i] = f;
    }

    // Write RLE compressed flags
    ushort i = 0;
    while (i < n_pts) {
        char f = flags[i];
        ushort run = 1;
        while (i + run < n_pts && flags[i + run] == f && run < 250) {
            run++;
        }
        if (run > 1) {
            put_u8(b, p, f | glyf::FLAG_REPEAT);
            put_u8(b, p, (char)(run - 1));
            i += run;
        } else {
            put_u8(b, p, f);
            i++;
        }
    }

    // Write X coordinates
    for (ushort k = 0; k < n_pts; k++) {
        int dx = dxs[k];
        if (dx == 0) continue;
        if (dx >= -255 && dx <= 255) {
            put_u8(b, p, (char)(dx < 0 ? -dx : dx));
        } else {
            put_i16(b, p, (short)dx);
        }
    }

    // Write Y coordinates
    for (ushort k = 0; k < n_pts; k++) {
        int dy = dys[k];
        if (dy == 0) continue;
        if (dy >= -255 && dy <= 255) {
            put_u8(b, p, (char)(dy < 0 ? -dy : dy));
        } else {
            put_i16(b, p, (short)dy);
        }
    }

    // Pad glyph record to 4-byte boundary (required for short loca * 2)
    while ((*p & 3) != 0) {
        put_u8(b, p, 0);
    }
}

fn void encode_composite_glyph_1(GlyfWriter* gw) {
    gw.offsets[gw.glyph_count++] = gw.pos;
    char* b = &gw.buf[0];
    uint* p = &gw.pos;

    put_i16(b, p, -1); // composite
    put_i16(b, p, 50);
    put_i16(b, p, 0);
    put_i16(b, p, 700);
    put_i16(b, p, 750);

    // Component 1: Glyph 3 (oval) scaled by 0.5, translated (+100, +100)
    ushort f1 = glyf::COMP_ARGS_XY | glyf::COMP_SCALE | glyf::COMP_MORE;
    put_u16(b, p, f1);
    put_u16(b, p, 3);
    put_u8(b, p, 100);
    put_u8(b, p, 100);
    put_i16(b, p, 8192); // 0.5 in F2Dot14

    // Component 2: Glyph 2 (curved triangle) translated (+260, +40), 16-bit args
    ushort f2 = glyf::COMP_ARG_WORDS | glyf::COMP_ARGS_XY;
    put_u16(b, p, f2);
    put_u16(b, p, 2);
    put_i16(b, p, 260);
    put_i16(b, p, 40);

    while ((*p & 3) != 0) put_u8(b, p, 0);
}

fn void encode_composite_glyph_2(GlyfWriter* gw) {
    gw.offsets[gw.glyph_count++] = gw.pos;
    char* b = &gw.buf[0];
    uint* p = &gw.pos;

    put_i16(b, p, -1);
    put_i16(b, p, 0);
    put_i16(b, p, -50);
    put_i16(b, p, 850);
    put_i16(b, p, 800);

    // Component 1: Glyph 4 with X/Y scale (0.75, 1.25), offset (-20, 30)
    ushort f1 = glyf::COMP_ARG_WORDS | glyf::COMP_ARGS_XY | glyf::COMP_XY_SCALE | glyf::COMP_MORE;
    put_u16(b, p, f1);
    put_u16(b, p, 4);
    put_i16(b, p, -20);
    put_i16(b, p, 30);
    put_i16(b, p, 12288); // 0.75
    put_i16(b, p, 20480); // 1.25

    // Component 2: Glyph 0 with 2x2 affine transform (0.5, 0.25, -0.25, 0.5), offset (320, 120)
    ushort f2 = glyf::COMP_ARG_WORDS | glyf::COMP_ARGS_XY | glyf::COMP_TWO_BY_TWO;
    put_u16(b, p, f2);
    put_u16(b, p, 0);
    put_i16(b, p, 320);
    put_i16(b, p, 120);
    put_i16(b, p, 8192);  // 0.5
    put_i16(b, p, 4096);  // 0.25
    put_i16(b, p, -4096); // -0.25
    put_i16(b, p, 8192);  // 0.5

    while ((*p & 3) != 0) put_u8(b, p, 0);
}

fn uint calc_checksum(char* data, uint off, uint len, bool is_head) {
    uint sum = 0;
    uint nlongs = (len + 3) / 4;
    for (uint i = 0; i < nlongs; i++) {
        if (is_head && i == 2) continue;
        uint p = off + i * 4;
        uint w = 0;
        for (uint k = 0; k < 4; k++) {
            uint bv = (k + i * 4 < len) ? (uint)data[p + k] : 0;
            w = (w << 8) | bv;
        }
        sum += w;
    }
    return sum;
}

fn uint build_synthetic_sfnt(SfntBuilder* out, bool long_loca) {
    GlyfWriter gw;
    gw.pos = 0;
    gw.glyph_count = 0;

    // Glyph 0: .notdef box with inner cutout (2 contours)
    {
        RawPt[8] pts = {
            { 100, 0, true }, { 100, 700, true }, { 500, 700, true }, { 500, 0, true },
            { 180, 80, true }, { 420, 80, true }, { 420, 620, true }, { 180, 620, true },
        };
        ushort[2] ends = { 3, 7 };
        encode_simple_glyph(&gw, &ends[0], 2, &pts[0], 8, 100, 0, 500, 700, true);
    }

    // Glyph 1: space (empty glyph)
    encode_simple_glyph(&gw, null, 0, null, 0, 0, 0, 0, 0, false);

    // Glyph 2: Curved triangle / arch (mix of on-curve & off-curve points + 16-bit deltas)
    {
        RawPt[6] pts = {
            { 50, 0, true },
            { 200, 720, true },
            { 350, 720, false },
            { 550, 0, true },
            { 420, 260, false },
            { 180, 260, false },
        };
        ushort[1] ends = { 5 };
        encode_simple_glyph(&gw, &ends[0], 1, &pts[0], 6, 50, 0, 550, 720, false);
    }

    // Glyph 3: Oval 'O' constructed purely of consecutive off-curve points (tests implied midpoints!)
    {
        RawPt[16] pts = {
            // Outer contour: 8 off-curve points -> 8 implied on-curve midpoints + 8 quads
            { 50, 350, false }, { 50, 680, false }, { 300, 680, false }, { 550, 680, false },
            { 550, 350, false }, { 550, 20, false }, { 300, 20, false }, { 50, 20, false },
            // Inner contour: 8 off-curve points (opposite winding)
            { 160, 350, false }, { 160, 120, false }, { 300, 120, false }, { 440, 120, false },
            { 440, 350, false }, { 440, 580, false }, { 300, 580, false }, { 160, 580, false },
        };
        ushort[2] ends = { 7, 15 };
        encode_simple_glyph(&gw, &ends[0], 2, &pts[0], 16, 50, 20, 550, 680, true);
    }

    // Glyph 4: Swept glyph 'e'-like contour with mixed short/long deltas & consecutive off-curve points
    {
        RawPt[10] pts = {
            { 80, 300, true },
            { 480, 300, true },
            { 480, 580, false },
            { 280, 640, false },
            { 60, 560, false },
            { 40, 240, false },
            { 140, 20, false },
            { 360, 10, false },
            { 470, 120, true },
            { 260, 220, false },
        };
        ushort[1] ends = { 9 };
        encode_simple_glyph(&gw, &ends[0], 1, &pts[0], 10, 40, 10, 480, 640, false);
    }

    // Glyph 5: Composite glyph 1
    encode_composite_glyph_1(&gw);

    // Glyph 6: Composite glyph 2
    encode_composite_glyph_2(&gw);

    // Glyph 7: Simple diamond exercising trailing hmtx lsb array
    {
        RawPt[4] pts = {
            { 300, 50, true }, { 520, 350, true }, { 300, 650, true }, { 80, 350, true },
        };
        ushort[1] ends = { 3 };
        encode_simple_glyph(&gw, &ends[0], 1, &pts[0], 4, 80, 50, 520, 650, false);
    }

    gw.offsets[gw.glyph_count] = gw.pos; // sentinel end offset for loca

    // Build SFNT container with 6 tables in alphabetical tag order:
    // glyf, head, hhea, hmtx, loca, maxp
    uint[6] tags = {
        sfnt::TAG_GLYF,
        sfnt::TAG_HEAD,
        sfnt::TAG_HHEA,
        sfnt::TAG_HMTX,
        sfnt::TAG_LOCA,
        sfnt::TAG_MAXP,
    };

    char* b = &out.buf[0];
    uint p = 0;
    put_u32(b, &p, 0x00010000); // sfntVersion
    put_u16(b, &p, 6);          // numTables
    put_u16(b, &p, 64);         // searchRange
    put_u16(b, &p, 2);          // entrySelector
    put_u16(b, &p, 32);         // rangeShift

    uint dir_start = p;
    p += 6 * 16; // reserve table directory

    uint[6] t_off;
    uint[6] t_len;

    // 0: glyf
    t_off[0] = p;
    for (uint i = 0; i < gw.pos; i++) put_u8(b, &p, gw.buf[i]);
    t_len[0] = p - t_off[0];
    while ((p & 3) != 0) put_u8(b, &p, 0);

    // 1: head (54 bytes)
    t_off[1] = p;
    put_u32(b, &p, 0x00010000); // version
    put_u32(b, &p, 0x00010000); // fontRevision
    put_u32(b, &p, 0);          // checkSumAdjustment
    put_u32(b, &p, 0x5F0F3CF5); // magicNumber
    put_u16(b, &p, 0x000B);     // flags
    put_u16(b, &p, 1000);       // unitsPerEm
    put_u32(b, &p, 0); put_u32(b, &p, 0); // created
    put_u32(b, &p, 0); put_u32(b, &p, 0); // modified
    put_i16(b, &p, 0);          // xMin
    put_i16(b, &p, -50);        // yMin
    put_i16(b, &p, 850);        // xMax
    put_i16(b, &p, 800);        // yMax
    put_u16(b, &p, 0);          // macStyle
    put_u16(b, &p, 8);          // lowestRecPPEM
    put_i16(b, &p, 2);          // fontDirectionHint
    put_i16(b, &p, long_loca ? 1 : 0); // indexToLocFormat
    put_i16(b, &p, 0);          // glyphDataFormat
    t_len[1] = p - t_off[1];
    while ((p & 3) != 0) put_u8(b, &p, 0);

    // 2: hhea (36 bytes)
    t_off[2] = p;
    put_u32(b, &p, 0x00010000); // major/minor
    put_i16(b, &p, 800);        // ascent
    put_i16(b, &p, -200);       // descent
    put_i16(b, &p, 50);         // lineGap
    put_u16(b, &p, 650);        // advanceWidthMax
    put_i16(b, &p, 0);          // minLeftSideBearing
    put_i16(b, &p, 0);          // minRightSideBearing
    put_i16(b, &p, 850);        // xMaxExtent
    put_i16(b, &p, 1);          // caretSlopeRise
    put_i16(b, &p, 0);          // caretSlopeRun
    put_i16(b, &p, 0);          // caretOffset
    put_i16(b, &p, 0); put_i16(b, &p, 0); put_i16(b, &p, 0); put_i16(b, &p, 0);
    put_i16(b, &p, 0);          // metricDataFormat
    put_u16(b, &p, 6);          // numberOfHMetrics (< numGlyphs=8 to test trailing lsb!)
    t_len[2] = p - t_off[2];
    while ((p & 3) != 0) put_u8(b, &p, 0);

    // 3: hmtx (6 * 4 + 2 * 2 = 28 bytes)
    t_off[3] = p;
    ushort[6] aws = { 600, 300, 620, 640, 560, 650 };
    short[8] lsbs = { 100, 0, 50, 50, 40, 50, 0, 80 };
    for (uint i = 0; i < 6; i++) {
        put_u16(b, &p, aws[i]);
        put_i16(b, &p, lsbs[i]);
    }
    for (uint i = 6; i < 8; i++) {
        put_i16(b, &p, lsbs[i]);
    }
    t_len[3] = p - t_off[3];
    while ((p & 3) != 0) put_u8(b, &p, 0);

    // 4: loca
    t_off[4] = p;
    for (uint i = 0; i <= gw.glyph_count; i++) {
        if (long_loca) {
            put_u32(b, &p, gw.offsets[i]);
        } else {
            put_u16(b, &p, (ushort)(gw.offsets[i] / 2));
        }
    }
    t_len[4] = p - t_off[4];
    while ((p & 3) != 0) put_u8(b, &p, 0);

    // 5: maxp (32 bytes)
    t_off[5] = p;
    put_u32(b, &p, 0x00010000);
    put_u16(b, &p, gw.glyph_count); // numGlyphs = 8
    put_u16(b, &p, 32);             // maxPoints
    put_u16(b, &p, 4);              // maxContours
    put_u16(b, &p, 64);             // maxCompositePoints
    put_u16(b, &p, 8);              // maxCompositeContours
    put_u16(b, &p, 1);              // maxZones
    put_u16(b, &p, 0);              // maxTwilightPoints
    put_u16(b, &p, 0);              // maxStorage
    put_u16(b, &p, 0);              // maxFunctionDefs
    put_u16(b, &p, 0);              // maxInstructionDefs
    put_u16(b, &p, 0);              // maxStackElements
    put_u16(b, &p, 8);              // maxSizeOfInstructions
    put_u16(b, &p, 4);              // maxComponentElements
    put_u16(b, &p, 2);              // maxComponentDepth
    t_len[5] = p - t_off[5];
    while ((p & 3) != 0) put_u8(b, &p, 0);

    // Populate table directory with exact checksums
    for (uint i = 0; i < 6; i++) {
        uint rec = dir_start + i * 16;
        uint csum = calc_checksum(b, t_off[i], t_len[i], i == 1);
        put_u32(b, &rec, tags[i]);
        put_u32(b, &rec, csum);
        put_u32(b, &rec, t_off[i]);
        put_u32(b, &rec, t_len[i]);
    }

    out.pos = p;
    return p;
}
