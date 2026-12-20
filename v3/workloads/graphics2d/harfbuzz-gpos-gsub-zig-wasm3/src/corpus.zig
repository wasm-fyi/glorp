const otf = @import("otf_reader.zig");
const shaper = @import("shaper.zig");

pub const Specimen = struct {
    text: []const u8,
    script: otf.Tag,
    features: []const shaper.FeatureRequest,
};

const FEATS_PROSE = [_]shaper.FeatureRequest{
    .{ .tag = otf.TAG_CCMP, .value = 1 },
    .{ .tag = otf.TAG_LIGA, .value = 1 },
    .{ .tag = otf.TAG_CALT, .value = 1 },
    .{ .tag = otf.TAG_KERN, .value = 1 },
    .{ .tag = otf.TAG_MARK, .value = 1 },
    .{ .tag = otf.TAG_MKMK, .value = 1 },
    .{ .tag = otf.TAG_DIST, .value = 1 },
};

const FEATS_EDITORIAL_DLIG = [_]shaper.FeatureRequest{
    .{ .tag = otf.TAG_CCMP, .value = 1 },
    .{ .tag = otf.TAG_LIGA, .value = 1 },
    .{ .tag = otf.TAG_DLIG, .value = 1 },
    .{ .tag = otf.TAG_CALT, .value = 1 },
    .{ .tag = otf.TAG_SALT, .value = 2 },
    .{ .tag = otf.TAG_KERN, .value = 1 },
    .{ .tag = otf.TAG_MARK, .value = 1 },
    .{ .tag = otf.TAG_MKMK, .value = 1 },
};

const FEATS_CODE_CLIG = [_]shaper.FeatureRequest{
    .{ .tag = otf.TAG_CLIG, .value = 1 },
    .{ .tag = otf.TAG_CALT, .value = 1 },
    .{ .tag = otf.TAG_KERN, .value = 1 },
    .{ .tag = otf.TAG_DIST, .value = 1 },
};

const FEATS_SMALLCAPS = [_]shaper.FeatureRequest{
    .{ .tag = otf.TAG_CCMP, .value = 1 },
    .{ .tag = otf.TAG_SMCP, .value = 1 },
    .{ .tag = otf.TAG_KERN, .value = 1 },
    .{ .tag = otf.TAG_MARK, .value = 1 },
    .{ .tag = otf.TAG_MKMK, .value = 1 },
};

pub const CORPUS = [_]Specimen{
    // 1. Heavy ligature + kerning + contextual alternates typography prose
    .{
        .text = "AVATAR WAVEFORM TYPOGRAPHY: Official waffle offices baffle swift craftspeople! " ++
            "To avoid awful flaws, VAST LYRIC QUARTZ panels verify fine floral figures, " ++
            "fluidly filtering fifty affluent officials (half-filled!) with Quaint quality.",
        .script = otf.TAG_LATN,
        .features = &FEATS_PROSE,
    },
    // 2. Stacked Unicode combining diacritics + precomposed ccmp decomposition + Mark-to-Ligature + Mark-to-Mark
    .{
        .text = "Cafe\u{0301} re\u{0301}sume\u{0301}, na\u{00EF}? No: na\u{0308}ive, " ++
            "e\u{0302}\u{0301}le\u{0300}ve, a\u{0323}\u{0302}\u{0301} o\u{0302}\u{0303}\u{0323} " ++
            "fi\u{0301}le fl\u{0308}ow ffi\u{0302}\u{0301}ce \u{00E9}l\u{00E0}n pi\u{00F1}ata fa\u{00E7}ade " ++
            "A\u{0302}\u{0301}V T\u{0308}o W\u{0300}a Y\u{0303}e\u{0323}\u{0301}!",
        .script = otf.TAG_LATN,
        .features = &FEATS_PROSE,
    },
    // 3. Historical discretionary ligatures (ct, st, Th) + stylistic alternates (salt=2) + calt
    .{
        .text = "The strict architect stood steadfast against the distinct coastal storm; " ++
            "acts of trust, fastest contrast, and Quests for graphic elegance glowed across " ++
            "vast galleries: Practical, Tactical, Classical, Factual, Statuesque.",
        .script = otf.TAG_LATN,
        .features = &FEATS_EDITORIAL_DLIG,
    },
    // 4. Code & math contextual ligatures (===, !==, !=, <=, >=, ->, =>)
    .{
        .text = "fn shape(a <= b, c >= d) -> Result => { if (x === y && p !== q && m != n) -> ok; " ++
            "let f(x) => (x <= 1024 && x >= 0) -> (x !== 0 && x === 42); return a != b => c; }",
        .script = otf.TAG_DFLT,
        .features = &FEATS_CODE_CLIG,
    },
    // 5. Small-caps display headlines with kerning + combining marks + ccmp decomposition
    .{
        .text = "Chapter IV: VAST TYPOGRAPHIC ARCHITECTURES & E\u{0301}tudes in OpenType Shaping! " ++
            "From \u{00E9}cole to fa\u{00E7}ade, WAYWARD QUARTZ PAVILIONS & LYRICAL FOUNTAINS.",
        .script = otf.TAG_LATN,
        .features = &FEATS_SMALLCAPS,
    },
    // 6. Dense multi-word paragraph stressing PairPos Format 1 + Format 2 + calt word-final 's' & 'f'
    .{
        .text = "Frequent shifts in kerning tables reveal subtle optical rhythms: AV, AW, AT, AY, " ++
            "FA, LT, LV, LW, LY, PA, Ta, Te, To, Tr, Tu, Ty, Va, Ve, Vo, Wa, We, Wo, Ya, Ye, Yo. " ++
            "When glyphs collide (f? f! f), contextual lookups substitute short-arm f and final s.",
        .script = otf.TAG_LATN,
        .features = &FEATS_PROSE,
    },
};
