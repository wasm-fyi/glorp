module font_corpus;

import ot_reader;

const uint FONT_BUF_CAP = 16384;
const int NUM_CORPUS_GLYPHS = 12;

struct FontBlob {
    char[FONT_BUF_CAP] bytes;
    uint length;
}

struct TableEntry {
    uint tag;
    uint offset;
    uint length;
}

fn void write_simple_glyph(
    ot_reader::BinWriter* w,
    short* xs,
    short* ys,
    char* on_curve,
    ushort* end_pts,
    int num_contours,
    int num_pts
) {
    short xmin = xs[0];
    short xmax = xs[0];
    short ymin = ys[0];
    short ymax = ys[0];
    for (int i = 1; i < num_pts; i++) {
        if (xs[i] < xmin) xmin = xs[i];
        if (xs[i] > xmax) xmax = xs[i];
        if (ys[i] < ymin) ymin = ys[i];
        if (ys[i] > ymax) ymax = ys[i];
    }
    ot_reader::bw_i16(w, (short)num_contours);
    ot_reader::bw_i16(w, xmin);
    ot_reader::bw_i16(w, ymin);
    ot_reader::bw_i16(w, xmax);
    ot_reader::bw_i16(w, ymax);
    for (int c = 0; c < num_contours; c++) {
        ot_reader::bw_u16(w, end_pts[c]);
    }
    ot_reader::bw_u16(w, 0); // instructionLength = 0
    for (int i = 0; i < num_pts; i++) {
        ot_reader::bw_u8(w, on_curve[i] != 0 ? 1 : 0);
    }
    short px = 0;
    for (int i = 0; i < num_pts; i++) {
        ot_reader::bw_i16(w, (short)(xs[i] - px));
        px = xs[i];
    }
    short py = 0;
    for (int i = 0; i < num_pts; i++) {
        ot_reader::bw_i16(w, (short)(ys[i] - py));
        py = ys[i];
    }
    if ((w.pos & 1) != 0) ot_reader::bw_u8(w, 0);
}

fn void write_composite_glyph(
    ot_reader::BinWriter* w,
    ushort gid0, short dx0, short dy0,
    ushort gid1, short dx1, short dy1, float scale1
) {
    ot_reader::bw_i16(w, -1); // composite
    ot_reader::bw_i16(w, 0);
    ot_reader::bw_i16(w, 0);
    ot_reader::bw_i16(w, 600);
    ot_reader::bw_i16(w, 800);

    // Component 0: 16-bit xy args + MORE_COMPONENTS + USE_MY_METRICS
    ot_reader::bw_u16(w, 0x0001 | 0x0002 | 0x0020 | 0x0200);
    ot_reader::bw_u16(w, gid0);
    ot_reader::bw_i16(w, dx0);
    ot_reader::bw_i16(w, dy0);

    // Component 1: 16-bit xy args + WE_HAVE_A_SCALE
    ot_reader::bw_u16(w, 0x0001 | 0x0002 | 0x0008);
    ot_reader::bw_u16(w, gid1);
    ot_reader::bw_i16(w, dx1);
    ot_reader::bw_i16(w, dy1);
    ot_reader::bw_f2dot14(w, scale1);
    if ((w.pos & 1) != 0) ot_reader::bw_u8(w, 0);
}

// Build packed points + packed deltas for one gvar tuple
fn uint write_tuple_data(
    ot_reader::BinWriter* w,
    ushort* pts,
    int pt_count,
    short* dx,
    short* dy
) {
    uint start = w.pos;
    if (pt_count <= 0) {
        ot_reader::bw_u8(w, 0); // all points
    } else {
        ot_reader::bw_u8(w, (char)pt_count);
        ot_reader::bw_u8(w, (char)(pt_count - 1));
        ushort prev = 0;
        for (int i = 0; i < pt_count; i++) {
            ot_reader::bw_u8(w, (char)(pts[i] - prev));
            prev = pts[i];
        }
    }
    int n = pt_count;
    // Write dx (word run for simplicity and precision)
    ot_reader::bw_u8(w, (char)(0x40 | (n - 1)));
    for (int i = 0; i < n; i++) ot_reader::bw_i16(w, dx[i]);
    // Write dy
    ot_reader::bw_u8(w, (char)(0x40 | (n - 1)));
    for (int i = 0; i < n; i++) ot_reader::bw_i16(w, dy[i]);
    return w.pos - start;
}

fn void build_variable_font(FontBlob* blob) {
    ot_reader::BinWriter w;
    ot_reader::bw_init(&w, &blob.bytes[0], FONT_BUF_CAP);

    const int NUM_TABLES = 9;
    TableEntry[NUM_TABLES] tables;

    // Reserve SFNT header (12 + 9*16 = 156 bytes)
    ot_reader::bw_u32(&w, 0x00010000);
    ot_reader::bw_u16(&w, (ushort)NUM_TABLES);
    ot_reader::bw_u16(&w, 128);
    ot_reader::bw_u16(&w, 3);
    ot_reader::bw_u16(&w, 16);
    for (int i = 0; i < NUM_TABLES * 16; i++) ot_reader::bw_u8(&w, 0);

    // 0: head
    tables[0].tag = ot_reader::TAG_HEAD;
    tables[0].offset = w.pos;
    ot_reader::bw_u32(&w, 0x00010000); // major.minor
    ot_reader::bw_u32(&w, 0x00010000); // fontRevision
    ot_reader::bw_u32(&w, 0);          // checkSumAdjustment
    ot_reader::bw_u32(&w, 0x5F0F3CF5); // magicNumber
    ot_reader::bw_u16(&w, 0x000B);     // flags
    ot_reader::bw_u16(&w, 1000);       // unitsPerEm
    for (int i = 0; i < 16; i++) ot_reader::bw_u8(&w, 0); // created/modified
    ot_reader::bw_i16(&w, -50);        // xMin
    ot_reader::bw_i16(&w, -200);       // yMin
    ot_reader::bw_i16(&w, 1100);       // xMax
    ot_reader::bw_i16(&w, 950);        // yMax
    ot_reader::bw_u16(&w, 0);          // macStyle
    ot_reader::bw_u16(&w, 8);          // lowestRecPPEM
    ot_reader::bw_i16(&w, 2);          // fontDirectionHint
    ot_reader::bw_i16(&w, 1);          // indexToLocFormat = 1 (long 32-bit offsets)
    ot_reader::bw_i16(&w, 0);          // glyphDataFormat
    tables[0].length = w.pos - tables[0].offset;
    ot_reader::bw_align4(&w);

    // 1: hhea
    tables[1].tag = ot_reader::TAG_HHEA;
    tables[1].offset = w.pos;
    ot_reader::bw_u32(&w, 0x00010000);
    ot_reader::bw_i16(&w, 800);        // ascender
    ot_reader::bw_i16(&w, -200);       // descender
    ot_reader::bw_i16(&w, 0);          // lineGap
    ot_reader::bw_u16(&w, 950);        // advanceWidthMax
    ot_reader::bw_i16(&w, -50);
    ot_reader::bw_i16(&w, -50);
    ot_reader::bw_i16(&w, 900);
    ot_reader::bw_i16(&w, 1);
    ot_reader::bw_i16(&w, 0);
    ot_reader::bw_i16(&w, 0);
    for (int i = 0; i < 5; i++) ot_reader::bw_i16(&w, 0);
    ot_reader::bw_i16(&w, 0);
    ot_reader::bw_u16(&w, NUM_CORPUS_GLYPHS); // numberOfHMetrics
    tables[1].length = w.pos - tables[1].offset;
    ot_reader::bw_align4(&w);

    // 2: maxp
    tables[2].tag = ot_reader::TAG_MAXP;
    tables[2].offset = w.pos;
    ot_reader::bw_u32(&w, 0x00010000);
    ot_reader::bw_u16(&w, NUM_CORPUS_GLYPHS);
    ot_reader::bw_u16(&w, 64);
    ot_reader::bw_u16(&w, 8);
    ot_reader::bw_u16(&w, 64);
    ot_reader::bw_u16(&w, 8);
    for (int i = 0; i < 9; i++) ot_reader::bw_u16(&w, 0);
    tables[2].length = w.pos - tables[2].offset;
    ot_reader::bw_align4(&w);

    // 3: hmtx
    tables[3].tag = ot_reader::TAG_HMTX;
    tables[3].offset = w.pos;
    ushort[NUM_CORPUS_GLYPHS] advs = { 500, 620, 560, 700, 580, 640, 600, 540, 720, 660, 620, 680 };
    short[NUM_CORPUS_GLYPHS] lsbs  = { 40,  45,  50,  35,  55,  40,  45,  60,  30,  50,  45,  40 };
    for (int i = 0; i < NUM_CORPUS_GLYPHS; i++) {
        ot_reader::bw_u16(&w, advs[i]);
        ot_reader::bw_i16(&w, lsbs[i]);
    }
    tables[3].length = w.pos - tables[3].offset;
    ot_reader::bw_align4(&w);

    // 4: glyf (and record offsets for loca)
    uint[NUM_CORPUS_GLYPHS + 1] glyf_offs;
    tables[4].tag = ot_reader::TAG_GLYF;
    tables[4].offset = w.pos;
    for (int gid = 0; gid < NUM_CORPUS_GLYPHS; gid++) {
        glyf_offs[gid] = w.pos - tables[4].offset;
        if (gid < 10) {
            // Build rich procedural 2-contour glyph (outer octagonal/curved frame + inner counter)
            short[20] xs;
            short[20] ys;
            char[20] oc;
            ushort[2] ends = { 11, 19 };
            int base_w = 420 + (gid * 23) % 140;
            int base_h = 660 + (gid * 31) % 90;
            int stem = 75 + (gid * 13) % 35;
            // Outer 12-point contour (mix of on-curve corners and off-curve quadratic handles)
            xs[0] = 50;             ys[0] = 0;            oc[0] = 1;
            xs[1] = (short)(base_w/2); ys[1] = -15;       oc[1] = 0;
            xs[2] = (short)base_w;  ys[2] = 0;            oc[2] = 1;
            xs[3] = (short)(base_w + 25); ys[3] = (short)(base_h/3); oc[3] = 0;
            xs[4] = (short)(base_w + 15); ys[4] = (short)(base_h/2); oc[4] = 1;
            xs[5] = (short)(base_w + 20); ys[5] = (short)(2*base_h/3); oc[5] = 0;
            xs[6] = (short)base_w;  ys[6] = (short)base_h; oc[6] = 1;
            xs[7] = (short)(base_w/2); ys[7] = (short)(base_h + 20); oc[7] = 0;
            xs[8] = 50;             ys[8] = (short)base_h; oc[8] = 1;
            xs[9] = 35;             ys[9] = (short)(2*base_h/3); oc[9] = 0;
            xs[10] = 45;            ys[10] = (short)(base_h/2); oc[10] = 1;
            xs[11] = 35;            ys[11] = (short)(base_h/3); oc[11] = 0;

            // Inner counter 8-point contour
            short ix0 = (short)(50 + stem);
            short ix1 = (short)(base_w - stem);
            short iy0 = (short)stem;
            short iy1 = (short)(base_h - stem);
            xs[12] = ix0; ys[12] = iy0; oc[12] = 1;
            xs[13] = ix0; ys[13] = (short)((iy0 + iy1)/2); oc[13] = 0;
            xs[14] = ix0; ys[14] = iy1; oc[14] = 1;
            xs[15] = (short)((ix0 + ix1)/2); ys[15] = iy1; oc[15] = 0;
            xs[16] = ix1; ys[16] = iy1; oc[16] = 1;
            xs[17] = ix1; ys[17] = (short)((iy0 + iy1)/2); oc[17] = 0;
            xs[18] = ix1; ys[18] = iy0; oc[18] = 1;
            xs[19] = (short)((ix0 + ix1)/2); ys[19] = iy0; oc[19] = 0;

            write_simple_glyph(&w, &xs[0], &ys[0], &oc[0], &ends[0], 2, 20);
        } else if (gid == 10) {
            // Composite glyph: gid 1 + scaled diacritic gid 2
            write_composite_glyph(&w, 1, 0, 0, 2, 120, 560, 0.38f);
        } else {
            // Composite glyph: gid 3 + ligature gid 4
            write_composite_glyph(&w, 3, -15, 0, 4, 240, 20, 0.88f);
        }
    }
    glyf_offs[NUM_CORPUS_GLYPHS] = w.pos - tables[4].offset;
    tables[4].length = w.pos - tables[4].offset;
    ot_reader::bw_align4(&w);

    // 5: loca
    tables[5].tag = ot_reader::TAG_LOCA;
    tables[5].offset = w.pos;
    for (int i = 0; i <= NUM_CORPUS_GLYPHS; i++) {
        ot_reader::bw_u32(&w, glyf_offs[i]);
    }
    tables[5].length = w.pos - tables[5].offset;
    ot_reader::bw_align4(&w);

    // 6: fvar (4 axes: wght, wdth, slnt, opsz)
    tables[6].tag = ot_reader::TAG_FVAR;
    tables[6].offset = w.pos;
    ot_reader::bw_u32(&w, 0x00010000); // version
    ot_reader::bw_u16(&w, 16);         // axesArrayOffset
    ot_reader::bw_u16(&w, 2);          // reserved
    ot_reader::bw_u16(&w, 4);          // axisCount
    ot_reader::bw_u16(&w, 20);         // axisSize
    ot_reader::bw_u16(&w, 0);          // instanceCount
    ot_reader::bw_u16(&w, 20);         // instanceSize
    // wght: 100..400..900
    ot_reader::bw_u32(&w, 0x77676874); ot_reader::bw_fixed(&w, 100.0f); ot_reader::bw_fixed(&w, 400.0f); ot_reader::bw_fixed(&w, 900.0f); ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 256);
    // wdth: 75..100..125
    ot_reader::bw_u32(&w, 0x77647468); ot_reader::bw_fixed(&w, 75.0f);  ot_reader::bw_fixed(&w, 100.0f); ot_reader::bw_fixed(&w, 125.0f); ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 257);
    // slnt: -12..0..12
    ot_reader::bw_u32(&w, 0x736c6e74); ot_reader::bw_fixed(&w, -12.0f); ot_reader::bw_fixed(&w, 0.0f);   ot_reader::bw_fixed(&w, 12.0f);  ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 258);
    // opsz: 8..14..72
    ot_reader::bw_u32(&w, 0x6f70737a); ot_reader::bw_fixed(&w, 8.0f);   ot_reader::bw_fixed(&w, 14.0f);  ot_reader::bw_fixed(&w, 72.0f);  ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 259);
    tables[6].length = w.pos - tables[6].offset;
    ot_reader::bw_align4(&w);

    // 7: avar (non-linear segment maps for 4 axes)
    tables[7].tag = ot_reader::TAG_AVAR;
    tables[7].offset = w.pos;
    ot_reader::bw_u32(&w, 0x00010000);
    ot_reader::bw_u16(&w, 0);
    ot_reader::bw_u16(&w, 4);
    // Axis 0 (wght): 5 knots
    ot_reader::bw_u16(&w, 5);
    ot_reader::bw_f2dot14(&w, -1.0f); ot_reader::bw_f2dot14(&w, -1.0f);
    ot_reader::bw_f2dot14(&w, -0.5f); ot_reader::bw_f2dot14(&w, -0.40f);
    ot_reader::bw_f2dot14(&w, 0.0f);  ot_reader::bw_f2dot14(&w, 0.0f);
    ot_reader::bw_f2dot14(&w, 0.5f);  ot_reader::bw_f2dot14(&w, 0.62f);
    ot_reader::bw_f2dot14(&w, 1.0f);  ot_reader::bw_f2dot14(&w, 1.0f);
    // Axis 1 (wdth): 3 knots
    ot_reader::bw_u16(&w, 3);
    ot_reader::bw_f2dot14(&w, -1.0f); ot_reader::bw_f2dot14(&w, -1.0f);
    ot_reader::bw_f2dot14(&w, 0.0f);  ot_reader::bw_f2dot14(&w, 0.0f);
    ot_reader::bw_f2dot14(&w, 1.0f);  ot_reader::bw_f2dot14(&w, 1.0f);
    // Axis 2 (slnt): 3 knots
    ot_reader::bw_u16(&w, 3);
    ot_reader::bw_f2dot14(&w, -1.0f); ot_reader::bw_f2dot14(&w, -1.0f);
    ot_reader::bw_f2dot14(&w, 0.0f);  ot_reader::bw_f2dot14(&w, 0.0f);
    ot_reader::bw_f2dot14(&w, 1.0f);  ot_reader::bw_f2dot14(&w, 1.0f);
    // Axis 3 (opsz): 4 knots
    ot_reader::bw_u16(&w, 4);
    ot_reader::bw_f2dot14(&w, -1.0f); ot_reader::bw_f2dot14(&w, -1.0f);
    ot_reader::bw_f2dot14(&w, 0.0f);  ot_reader::bw_f2dot14(&w, 0.0f);
    ot_reader::bw_f2dot14(&w, 0.35f); ot_reader::bw_f2dot14(&w, 0.55f);
    ot_reader::bw_f2dot14(&w, 1.0f);  ot_reader::bw_f2dot14(&w, 1.0f);
    tables[7].length = w.pos - tables[7].offset;
    ot_reader::bw_align4(&w);

    // 8: gvar (Offset32 flags=1, 4 shared tuples, sparse delta points triggering IUP + phantom points!)
    tables[8].tag = ot_reader::TAG_GVAR;
    tables[8].offset = w.pos;
    uint gvar_start = w.pos;
    ot_reader::bw_u32(&w, 0x00010000);       // major.minor
    ot_reader::bw_u16(&w, 4);                // axisCount
    ot_reader::bw_u16(&w, 4);                // sharedTupleCount
    uint shared_tuples_pos = w.pos;
    ot_reader::bw_u32(&w, 0);                // sharedTuplesOffset (patch)
    ot_reader::bw_u16(&w, NUM_CORPUS_GLYPHS);
    ot_reader::bw_u16(&w, 1);                // flags = Offset32
    uint data_array_pos = w.pos;
    ot_reader::bw_u32(&w, 0);                // glyphVariationDataArrayOffset (patch)

    uint off_table_pos = w.pos;
    for (int i = 0; i <= NUM_CORPUS_GLYPHS; i++) ot_reader::bw_u32(&w, 0);

    // Shared tuples (4 x 4 F2Dot14)
    ot_reader::bw_patch_u32(&w, shared_tuples_pos, w.pos - gvar_start);
    // Tuple 0: wght = +1
    ot_reader::bw_f2dot14(&w, 1.0f);  ot_reader::bw_f2dot14(&w, 0.0f);  ot_reader::bw_f2dot14(&w, 0.0f); ot_reader::bw_f2dot14(&w, 0.0f);
    // Tuple 1: wght = -1
    ot_reader::bw_f2dot14(&w, -1.0f); ot_reader::bw_f2dot14(&w, 0.0f);  ot_reader::bw_f2dot14(&w, 0.0f); ot_reader::bw_f2dot14(&w, 0.0f);
    // Tuple 2: wdth = -1
    ot_reader::bw_f2dot14(&w, 0.0f);  ot_reader::bw_f2dot14(&w, -1.0f); ot_reader::bw_f2dot14(&w, 0.0f); ot_reader::bw_f2dot14(&w, 0.0f);
    // Tuple 3: slnt = -1
    ot_reader::bw_f2dot14(&w, 0.0f);  ot_reader::bw_f2dot14(&w, 0.0f);  ot_reader::bw_f2dot14(&w, -1.0f); ot_reader::bw_f2dot14(&w, 0.0f);

    uint data_array_start = w.pos;
    ot_reader::bw_patch_u32(&w, data_array_pos, data_array_start - gvar_start);

    // Write per-glyph variation data
    // Sparse points for simple 20-point glyphs: outer corners (0,2,4,6,8,10), inner corners (12,14,16,18), plus phantom pp2 (21)
    ushort[11] sparse_pts = { 0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 21 };
    for (int gid = 0; gid < NUM_CORPUS_GLYPHS; gid++) {
        ot_reader::bw_patch_u32(&w, off_table_pos + (uint)gid * 4, w.pos - data_array_start);
        uint gv_start = w.pos;
        if (gid < 10) {
            // 5 tuples: 4 shared + 1 intermediate region on opsz (0..0.5..1.0)
            ot_reader::bw_u16(&w, 5); // tupleVariationCount (no shared points, each has private)
            uint hdr_data_off_pos = w.pos;
            ot_reader::bw_u16(&w, 0); // dataOffset

            uint[5] sz_pos;
            // Tuple 0: shared 0 + PRIVATE_POINT_NUMBERS
            sz_pos[0] = w.pos; ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 0x2000 | 0);
            // Tuple 1: shared 1 + PRIVATE_POINT_NUMBERS
            sz_pos[1] = w.pos; ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 0x2000 | 1);
            // Tuple 2: shared 2 + PRIVATE_POINT_NUMBERS
            sz_pos[2] = w.pos; ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 0x2000 | 2);
            // Tuple 3: shared 3 + PRIVATE_POINT_NUMBERS
            sz_pos[3] = w.pos; ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 0x2000 | 3);
            // Tuple 4: embedded peak (wght=1, opsz=0.5) + intermediate region + private points
            sz_pos[4] = w.pos; ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 0x8000 | 0x4000 | 0x2000);
            ot_reader::bw_f2dot14(&w, 1.0f); ot_reader::bw_f2dot14(&w, 0.0f); ot_reader::bw_f2dot14(&w, 0.0f); ot_reader::bw_f2dot14(&w, 0.5f);
            ot_reader::bw_f2dot14(&w, 0.2f); ot_reader::bw_f2dot14(&w, -1.0f); ot_reader::bw_f2dot14(&w, -1.0f); ot_reader::bw_f2dot14(&w, 0.0f);
            ot_reader::bw_f2dot14(&w, 1.0f); ot_reader::bw_f2dot14(&w, 1.0f);  ot_reader::bw_f2dot14(&w, 1.0f);  ot_reader::bw_f2dot14(&w, 1.0f);

            ot_reader::bw_patch_u16(&w, hdr_data_off_pos, (ushort)(w.pos - gv_start));

            short k = (short)(gid * 3);
            // Tuple 0 deltas (bold: wider outer, thicker stems, +48 advanceWidth on pp2)
            short[11] dx0 = { -15, (short)(40+k), (short)(45+k), (short)(40+k), -15, -20, 28, 28, -22, -22, 48 };
            short[11] dy0 = { -8,  -8,            0,             12,            12,  0,   32, -32, -32, 32,  0 };
            ot_reader::bw_patch_u16(&w, sz_pos[0], (ushort)write_tuple_data(&w, &sparse_pts[0], 11, &dx0[0], &dy0[0]));

            // Tuple 1 deltas (thin)
            short[11] dx1 = { 10, -25, -25, -25, 10, 12, -20, -20, 18, 18, -32 };
            short[11] dy1 = { 5,  5,   0,   -6,  -6, 0,  -20, 20,  20, -20, 0 };
            ot_reader::bw_patch_u16(&w, sz_pos[1], (ushort)write_tuple_data(&w, &sparse_pts[0], 11, &dx1[0], &dy1[0]));

            // Tuple 2 deltas (condensed)
            short[11] dx2 = { -5, -90, -95, -90, -5, -5, -18, -18, -72, -72, -110 };
            short[11] dy2 = { 0,  0,   0,   0,   0,  0,  0,   0,   0,   0,   0 };
            ot_reader::bw_patch_u16(&w, sz_pos[2], (ushort)write_tuple_data(&w, &sparse_pts[0], 11, &dx2[0], &dy2[0]));

            // Tuple 3 deltas (slanted italic shear: x += 0.21 * y)
            short[11] dx3 = { 0, 0, 70, 145, 145, 70, 18, 122, 122, 18, 0 };
            short[11] dy3 = { 0, 0, -4, -8,  0,   -4, 0,  -6,  -6,  0,  0 };
            ot_reader::bw_patch_u16(&w, sz_pos[3], (ushort)write_tuple_data(&w, &sparse_pts[0], 11, &dx3[0], &dy3[0]));

            // Tuple 4 deltas (optical display ink-trap adjustment)
            short[11] dx4 = { 4, -6, -4, -6, 4, 2, -10, -10, 10, 10, 16 };
            short[11] dy4 = { -12, -12, 0, 14, 14, 0, 10, -10, -10, 10, 0 };
            ot_reader::bw_patch_u16(&w, sz_pos[4], (ushort)write_tuple_data(&w, &sparse_pts[0], 11, &dx4[0], &dy4[0]));
        } else {
            // Composite glyph variation: tweak first 4 points + phantom point
            ushort[5] cpts = { 0, 1, 2, 3, 4 };
            ot_reader::bw_u16(&w, 1);
            uint hdr_data_off_pos = w.pos;
            ot_reader::bw_u16(&w, 0);
            uint sz_p = w.pos; ot_reader::bw_u16(&w, 0); ot_reader::bw_u16(&w, 0x2000 | 0);
            ot_reader::bw_patch_u16(&w, hdr_data_off_pos, (ushort)(w.pos - gv_start));
            short[5] cdx = { -8, 18, 22, 18, 36 };
            short[5] cdy = { 0, 12, 12, 0, 0 };
            ot_reader::bw_patch_u16(&w, sz_p, (ushort)write_tuple_data(&w, &cpts[0], 5, &cdx[0], &cdy[0]));
        }
        if ((w.pos & 1) != 0) ot_reader::bw_u8(&w, 0);
    }
    ot_reader::bw_patch_u32(&w, off_table_pos + (uint)NUM_CORPUS_GLYPHS * 4, w.pos - data_array_start);
    tables[8].length = w.pos - tables[8].offset;
    ot_reader::bw_align4(&w);

    // Patch SFNT table directory
    for (int i = 0; i < NUM_TABLES; i++) {
        uint rec = 12 + (uint)i * 16;
        ot_reader::bw_patch_u32(&w, rec + 0, tables[i].tag);
        ot_reader::bw_patch_u32(&w, rec + 4, 0);
        ot_reader::bw_patch_u32(&w, rec + 8, tables[i].offset);
        ot_reader::bw_patch_u32(&w, rec + 12, tables[i].length);
    }
    blob.length = w.pos;
}
