module glyphs;

import truetype;

extern(C) @nogc nothrow:

struct GlyphSpec {
    immutable(ContourVertex)* verts;
    uint numVerts;
    float xMin, yMin, xMax, yMax;
}

// Glyph 'A': outer CCW + inner triangular hole CW (in 1000-em space, Y-down for rasterizer)
private immutable ContourVertex[11] GLYPH_A = [
    ContourVertex(500, 80, 0, 0, VMOVE),
    ContourVertex(120, 900, 0, 0, VLINE),
    ContourVertex(260, 900, 0, 0, VLINE),
    ContourVertex(340, 680, 0, 0, VLINE),
    ContourVertex(660, 680, 0, 0, VLINE),
    ContourVertex(740, 900, 0, 0, VLINE),
    ContourVertex(880, 900, 0, 0, VLINE),
    ContourVertex(500, 80, 0, 0, VLINE),
    // inner counter hole (opposite winding)
    ContourVertex(500, 260, 0, 0, VMOVE),
    ContourVertex(615, 570, 0, 0, VLINE),
    ContourVertex(385, 570, 0, 0, VLINE),
];

// Glyph 'B': quadratic curved bowls + two inner counter holes
private immutable ContourVertex[20] GLYPH_B = [
    ContourVertex(160, 80, 0, 0, VMOVE),
    ContourVertex(160, 900, 0, 0, VLINE),
    ContourVertex(560, 900, 0, 0, VLINE),
    ContourVertex(810, 740, 810, 900, VCURVE),
    ContourVertex(660, 480, 810, 560, VCURVE),
    ContourVertex(780, 250, 780, 400, VCURVE),
    ContourVertex(540, 80, 780, 80, VCURVE),
    ContourVertex(160, 80, 0, 0, VLINE),
    // Top hole
    ContourVertex(290, 190, 0, 0, VMOVE),
    ContourVertex(520, 190, 0, 0, VLINE),
    ContourVertex(650, 290, 650, 190, VCURVE),
    ContourVertex(520, 420, 650, 420, VCURVE),
    ContourVertex(290, 420, 0, 0, VLINE),
    ContourVertex(290, 190, 0, 0, VLINE),
    // Bottom hole
    ContourVertex(290, 530, 0, 0, VMOVE),
    ContourVertex(540, 530, 0, 0, VLINE),
    ContourVertex(680, 660, 680, 530, VCURVE),
    ContourVertex(540, 790, 680, 790, VCURVE),
    ContourVertex(290, 790, 0, 0, VLINE),
    ContourVertex(290, 530, 0, 0, VLINE),
];

// Glyph 'e': curved lowercase 'e' with crossbar & eye hole
private immutable ContourVertex[18] GLYPH_E = [
    ContourVertex(820, 530, 0, 0, VMOVE),
    ContourVertex(240, 530, 0, 0, VLINE),
    ContourVertex(340, 760, 240, 700, VCURVE),
    ContourVertex(560, 800, 440, 800, VCURVE),
    ContourVertex(770, 720, 690, 800, VCURVE),
    ContourVertex(810, 820, 0, 0, VLINE),
    ContourVertex(540, 910, 700, 910, VCURVE),
    ContourVertex(200, 760, 320, 910, VCURVE),
    ContourVertex(110, 510, 110, 650, VCURVE),
    ContourVertex(220, 230, 110, 340, VCURVE),
    ContourVertex(510, 140, 340, 140, VCURVE),
    ContourVertex(760, 270, 670, 140, VCURVE),
    ContourVertex(820, 530, 820, 400, VCURVE),
    // Eye hole
    ContourVertex(250, 430, 0, 0, VMOVE),
    ContourVertex(700, 430, 0, 0, VLINE),
    ContourVertex(630, 260, 690, 320, VCURVE),
    ContourVertex(480, 240, 570, 240, VCURVE),
    ContourVertex(250, 430, 310, 240, VCURVE),
];

// Glyph 'S': doubly curved quadratic spline
private immutable ContourVertex[15] GLYPH_S = [
    ContourVertex(740, 210, 0, 0, VMOVE),
    ContourVertex(520, 150, 650, 150, VCURVE),
    ContourVertex(300, 280, 320, 150, VCURVE),
    ContourVertex(470, 440, 290, 390, VCURVE),
    ContourVertex(710, 550, 620, 490, VCURVE),
    ContourVertex(780, 740, 810, 630, VCURVE),
    ContourVertex(490, 910, 700, 910, VCURVE),
    ContourVertex(200, 840, 310, 910, VCURVE),
    ContourVertex(250, 720, 0, 0, VLINE),
    ContourVertex(490, 790, 350, 790, VCURVE),
    ContourVertex(650, 710, 630, 790, VCURVE),
    ContourVertex(470, 560, 650, 620, VCURVE),
    ContourVertex(220, 440, 310, 510, VCURVE),
    ContourVertex(170, 260, 150, 350, VCURVE),
    ContourVertex(510, 70, 250, 70, VCURVE),
];

// Glyph 'O': smooth outer ring + inner oval hole
private immutable ContourVertex[10] GLYPH_O = [
    ContourVertex(500, 80, 0, 0, VMOVE),
    ContourVertex(120, 490, 120, 80, VCURVE),
    ContourVertex(500, 900, 120, 900, VCURVE),
    ContourVertex(880, 490, 880, 900, VCURVE),
    ContourVertex(500, 80, 880, 80, VCURVE),
    // inner hole
    ContourVertex(500, 210, 0, 0, VMOVE),
    ContourVertex(740, 490, 740, 210, VCURVE),
    ContourVertex(500, 770, 740, 770, VCURVE),
    ContourVertex(260, 490, 260, 770, VCURVE),
    ContourVertex(500, 210, 260, 210, VCURVE),
];

immutable GlyphSpec[5] GLYPH_BANK = [
    GlyphSpec(GLYPH_A.ptr, 11, 100, 60, 900, 920),
    GlyphSpec(GLYPH_B.ptr, 20, 140, 60, 830, 920),
    GlyphSpec(GLYPH_E.ptr, 18, 90, 120, 840, 930),
    GlyphSpec(GLYPH_S.ptr, 15, 130, 50, 830, 930),
    GlyphSpec(GLYPH_O.ptr, 10, 100, 60, 900, 920),
];
