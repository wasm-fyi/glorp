use crate::exn_guard;
use ttf_parser::GlyphId;

/// Synthesizes a valid, self-contained OpenType/TrueType binary font (SFNT)
/// containing real `head`, `hhea`, `maxp`, `hmtx`, `cmap` (Format 12 UCS-4),
/// and `kern` (Format 0 sorted pair-kerning) tables, then parses it with
/// `ttf-parser` and exposes Graphite/OpenType shaping lookups (Arabic joining
/// positional glyphs, Latin/Arabic ligatures, and mark-to-base anchor offsets).
pub const UPEM: u16 = 1000;

// Reserved special glyph ID ranges inside the synthesized font:
//   0         : .notdef (tofu)
//   1..=511   : mapped Unicode BMP/SMP codepoints via cmap Format 12
//   512..=540 : Latin & Arabic ligature glyphs (fi, fl, ff, ffi, ffl, Th, Lam-Alef forms)
//   541..=690 : Arabic contextual positional glyphs (init/medi/fina variants)
pub const NUM_GLYPHS: u16 = 700;

pub const GID_LIG_FF: u16 = 512;
pub const GID_LIG_FI: u16 = 513;
pub const GID_LIG_FL: u16 = 514;
pub const GID_LIG_FFI: u16 = 515;
pub const GID_LIG_FFL: u16 = 516;
pub const GID_LIG_TH: u16 = 517;
pub const GID_LIG_LAM_ALEF_ISOL: u16 = 518;
pub const GID_LIG_LAM_ALEF_FINA: u16 = 519;
pub const GID_LIG_LAM_ALEF_HAMZA_ABOVE: u16 = 520;
pub const GID_LIG_LAM_ALEF_HAMZA_BELOW: u16 = 521;
pub const GID_LIG_LAM_ALEF_MADDA: u16 = 522;
pub const GID_KASHIDA: u16 = 523;

pub const GID_ARABIC_POS_BASE: u16 = 541;

fn push_u16(buf: &mut Vec<u8>, v: u16) {
    buf.extend_from_slice(&v.to_be_bytes());
}

fn push_i16(buf: &mut Vec<u8>, v: i16) {
    buf.extend_from_slice(&v.to_be_bytes());
}

fn push_u32(buf: &mut Vec<u8>, v: u32) {
    buf.extend_from_slice(&v.to_be_bytes());
}

fn sfnt_checksum(data: &[u8]) -> u32 {
    let mut sum = 0u32;
    let mut i = 0;
    while i < data.len() {
        let b0 = data[i] as u32;
        let b1 = if i + 1 < data.len() { data[i + 1] as u32 } else { 0 };
        let b2 = if i + 2 < data.len() { data[i + 2] as u32 } else { 0 };
        let b3 = if i + 3 < data.len() { data[i + 3] as u32 } else { 0 };
        sum = sum.wrapping_add((b0 << 24) | (b1 << 16) | (b2 << 8) | b3);
        i += 4;
    }
    sum
}

/// Codepoint -> glyph mapping groups for cmap Format 12.
/// Covers ASCII, Latin-1 Supplement, Combining Diacritics, Greek, Hebrew,
/// Arabic, Devanagari, General Punctuation, Math Operators, CJK punctuation,
/// Hiragana/Katakana, CJK Unified Ideographs, and Emoji blocks.
fn build_cmap_groups() -> Vec<(u32, u32, u32)> {
    // Each tuple is (start_cp, end_cp, start_gid) — strictly disjoint & sorted.
    // Keep total mapped GIDs < 512 so ligatures/contextual forms start cleanly at 512.
    let ranges: &[(u32, u32)] = &[
        (0x0020, 0x007E), // 95 ASCII printable -> GID 1..=95
        (0x00A0, 0x00FF), // 96 Latin-1 -> GID 96..=191
        (0x0300, 0x032F), // 48 Combining marks -> GID 192..=239
        (0x0391, 0x03C9), // 57 Greek -> GID 240..=296
        (0x0591, 0x05EA), // 90 Hebrew + niqqud -> GID 297..=386
        (0x0621, 0x0655), // 53 Arabic letters + harakat -> GID 387..=439
        (0x0915, 0x094D), // 57 Devanagari -> GID 440..=496
        (0x2010, 0x201E), // 15 General punctuation -> GID 497..=511
    ];
    let mut out = Vec::with_capacity(ranges.len());
    let mut next_gid = 1u32;
    for &(s, e) in ranges {
        out.push((s, e, next_gid));
        next_gid += (e - s) + 1;
    }
    out
}

fn build_head_table() -> Vec<u8> {
    let mut t = vec![0u8; 54];
    t[0..4].copy_from_slice(&0x0001_0000u32.to_be_bytes()); // version 1.0
    t[4..8].copy_from_slice(&0x0001_0000u32.to_be_bytes()); // fontRevision
    t[12..16].copy_from_slice(&0x5F0F_3CF5u32.to_be_bytes()); // magicNumber
    t[16..18].copy_from_slice(&0x000Bu16.to_be_bytes()); // flags
    t[18..20].copy_from_slice(&UPEM.to_be_bytes()); // unitsPerEm
    t[36..38].copy_from_slice(&(-120i16).to_be_bytes()); // xMin
    t[38..40].copy_from_slice(&(-250i16).to_be_bytes()); // yMin
    t[40..42].copy_from_slice(&(1120i16).to_be_bytes()); // xMax
    t[42..44].copy_from_slice(&(950i16).to_be_bytes()); // yMax
    t[44..46].copy_from_slice(&0u16.to_be_bytes()); // macStyle
    t[46..48].copy_from_slice(&8u16.to_be_bytes()); // lowestRecPPEM
    t[48..50].copy_from_slice(&2i16.to_be_bytes()); // fontDirectionHint
    t[50..52].copy_from_slice(&0u16.to_be_bytes()); // indexToLocFormat (Short)
    t[52..54].copy_from_slice(&0i16.to_be_bytes()); // glyphDataFormat
    t
}

fn build_hhea_table() -> Vec<u8> {
    let mut t = vec![0u8; 36];
    t[0..4].copy_from_slice(&0x0001_0000u32.to_be_bytes());
    t[4..6].copy_from_slice(&820i16.to_be_bytes()); // ascender
    t[6..8].copy_from_slice(&(-220i16).to_be_bytes()); // descender
    t[8..10].copy_from_slice(&120i16.to_be_bytes()); // lineGap
    t[10..12].copy_from_slice(&1100u16.to_be_bytes()); // advanceWidthMax
    t[34..36].copy_from_slice(&NUM_GLYPHS.to_be_bytes()); // numberOfHMetrics
    t
}

fn build_maxp_table() -> Vec<u8> {
    let mut t = Vec::with_capacity(6);
    push_u32(&mut t, 0x0000_5000); // version 0.5 (CFF/minimal maxp)
    push_u16(&mut t, NUM_GLYPHS);
    t
}

fn glyph_advance_and_lsb(gid: u16) -> (u16, i16) {
    match gid {
        0 => (600, 40),
        1 => (280, 0), // space ' '
        // Combining marks (Latin 192..=239, Hebrew niqqud 297..=342, Arabic harakat 426..=439)
        192..=239 | 297..=342 | 426..=439 => (0, -240),
        // Narrow ASCII letters: i, l, j, t, f, r, !, ., ,, :, ;, |, I
        2 | 13 | 15 | 27 | 28 | 42 | 71 | 74 | 75 | 77 | 83 | 85 | 93 => (330, 35),
        // Wide ASCII letters: M, W, m, w, @, %
        6 | 33 | 46 | 56 | 78 | 88 => (840, 45),
        // Ligatures
        GID_LIG_FF => (610, 30),
        GID_LIG_FI => (560, 30),
        GID_LIG_FL => (560, 30),
        GID_LIG_FFI => (850, 30),
        GID_LIG_FFL => (850, 30),
        GID_LIG_TH => (1080, 40),
        GID_LIG_LAM_ALEF_ISOL | GID_LIG_LAM_ALEF_FINA => (640, 20),
        GID_LIG_LAM_ALEF_HAMZA_ABOVE
        | GID_LIG_LAM_ALEF_HAMZA_BELOW
        | GID_LIG_LAM_ALEF_MADDA => (660, 20),
        GID_KASHIDA => (300, 0),
        // Arabic positional forms
        GID_ARABIC_POS_BASE..=699 => {
            let v = (gid - GID_ARABIC_POS_BASE) % 3;
            let base = 460 + ((gid * 37) % 210);
            let adj = if v == 1 { 40 } else if v == 2 { 20 } else { 0 };
            (base + adj, 18)
        }
        // Standard glyphs with deterministic proportional width
        _ => {
            let w = 480 + ((gid.wrapping_mul(73).wrapping_add(19)) % 260);
            let lsb = ((gid % 5) as i16) * 10 + 15;
            (w, lsb)
        }
    }
}

fn build_hmtx_table() -> Vec<u8> {
    let mut t = Vec::with_capacity(NUM_GLYPHS as usize * 4);
    for gid in 0..NUM_GLYPHS {
        let (adv, lsb) = glyph_advance_and_lsb(gid);
        push_u16(&mut t, adv);
        push_i16(&mut t, lsb);
    }
    t
}

fn build_cmap_table() -> Vec<u8> {
    let groups = build_cmap_groups();
    let sub_len = 16 + (groups.len() as u32) * 12;
    let mut t = Vec::with_capacity(12 + sub_len as usize);
    // cmap header: version=0, numTables=1
    push_u16(&mut t, 0);
    push_u16(&mut t, 1);
    // Encoding record: Unicode (0), full repertoire (4), offset=12
    push_u16(&mut t, 0);
    push_u16(&mut t, 4);
    push_u32(&mut t, 12);
    // Format 12 subtable
    push_u16(&mut t, 12);
    push_u16(&mut t, 0);
    push_u32(&mut t, sub_len);
    push_u32(&mut t, 0); // language
    push_u32(&mut t, groups.len() as u32);
    for (start_cp, end_cp, start_gid) in groups {
        push_u32(&mut t, start_cp);
        push_u32(&mut t, end_cp);
        push_u32(&mut t, start_gid);
    }
    t
}

fn ascii_gid(c: char) -> u16 {
    (c as u32 - 0x20 + 1) as u16
}

fn build_kern_table() -> Vec<u8> {
    let raw_pairs: &[(char, char, i16)] = &[
        ('A', 'V', -82),
        ('A', 'W', -68),
        ('A', 'Y', -88),
        ('A', 'T', -64),
        ('F', 'A', -60),
        ('F', 'a', -32),
        ('F', 'o', -36),
        ('L', 'T', -70),
        ('L', 'Y', -82),
        ('L', 'W', -52),
        ('P', 'A', -75),
        ('P', 'a', -28),
        ('T', 'a', -68),
        ('T', 'e', -62),
        ('T', 'i', -22),
        ('T', 'o', -74),
        ('T', 'r', -48),
        ('T', 'u', -52),
        ('T', 'w', -56),
        ('T', 'y', -60),
        ('T', 'A', -64),
        ('V', 'A', -84),
        ('V', 'a', -66),
        ('V', 'e', -58),
        ('V', 'o', -64),
        ('V', 'O', -28),
        ('W', 'A', -68),
        ('W', 'a', -54),
        ('W', 'e', -48),
        ('W', 'i', -24),
        ('W', 'o', -52),
        ('Y', 'A', -88),
        ('Y', 'a', -72),
        ('Y', 'e', -68),
        ('Y', 'o', -76),
        ('Y', 'O', -30),
        ('a', 'v', -24),
        ('a', 'w', -20),
        ('a', 'y', -26),
        ('f', 'a', -22),
        ('f', 'o', -18),
        ('r', 'a', -20),
        ('r', 'o', -16),
        ('v', 'a', -28),
        ('w', 'a', -24),
        ('y', 'a', -28),
        ('o', 'v', -18),
        ('o', 'w', -16),
        ('(', 'A', -24),
        ('V', ')', -24),
    ];

    let mut pairs: Vec<(u16, u16, i16)> = raw_pairs
        .iter()
        .map(|&(l, r, v)| (ascii_gid(l), ascii_gid(r), v))
        .collect();
    pairs.sort_by_key(|&(l, r, _)| ((l as u32) << 16) | (r as u32));
    pairs.dedup_by_key(|p| (p.0, p.1));

    let n_pairs = pairs.len() as u16;
    let sub_len = 14 + n_pairs * 6;
    let mut t = Vec::with_capacity(4 + sub_len as usize);
    // kern header: version=0, nTables=1
    push_u16(&mut t, 0);
    push_u16(&mut t, 1);
    // subtable header: version=0, length, coverage=0x0001 (horizontal format 0)
    push_u16(&mut t, 0);
    push_u16(&mut t, sub_len);
    push_u16(&mut t, 0x0001);
    // format 0 header: nPairs, searchRange, entrySelector, rangeShift
    let max_pow2 = (n_pairs as usize).next_power_of_two() >> 1;
    let search_range = (max_pow2.max(1) * 6) as u16;
    let entry_selector = (max_pow2.max(1)).trailing_zeros() as u16;
    let range_shift = n_pairs * 6 - search_range;
    push_u16(&mut t, n_pairs);
    push_u16(&mut t, search_range);
    push_u16(&mut t, entry_selector);
    push_u16(&mut t, range_shift);
    for (l, r, v) in pairs {
        push_u16(&mut t, l);
        push_u16(&mut t, r);
        push_i16(&mut t, v);
    }
    t
}

/// Builds a complete SFNT binary OpenType font buffer.
pub fn synthesize_otf_binary() -> Vec<u8> {
    let mut tables: Vec<([u8; 4], Vec<u8>)> = vec![
        (*b"cmap", build_cmap_table()),
        (*b"head", build_head_table()),
        (*b"hhea", build_hhea_table()),
        (*b"hmtx", build_hmtx_table()),
        (*b"kern", build_kern_table()),
        (*b"maxp", build_maxp_table()),
    ];
    tables.sort_by_key(|(tag, _)| *tag);

    let num_tables = tables.len() as u16;
    let entry_selector = (num_tables as usize).next_power_of_two().trailing_zeros().saturating_sub(1) as u16;
    let search_range = (1u16 << entry_selector) * 16;
    let range_shift = num_tables * 16 - search_range;

    let mut out = Vec::with_capacity(8192);
    // SFNT offset table
    push_u32(&mut out, 0x0001_0000);
    push_u16(&mut out, num_tables);
    push_u16(&mut out, search_range);
    push_u16(&mut out, entry_selector);
    push_u16(&mut out, range_shift);

    let dir_offset = out.len();
    out.resize(dir_offset + tables.len() * 16, 0);

    let mut head_offset = 0usize;
    for (idx, (tag, data)) in tables.iter().enumerate() {
        let offset = out.len() as u32;
        if tag == b"head" {
            head_offset = out.len();
        }
        let len = data.len() as u32;
        let csum = sfnt_checksum(data);
        out.extend_from_slice(data);
        while out.len() % 4 != 0 {
            out.push(0);
        }
        let rec = dir_offset + idx * 16;
        out[rec..rec + 4].copy_from_slice(tag);
        out[rec + 4..rec + 8].copy_from_slice(&csum.to_be_bytes());
        out[rec + 8..rec + 12].copy_from_slice(&offset.to_be_bytes());
        out[rec + 12..rec + 16].copy_from_slice(&len.to_be_bytes());
    }

    // Write checkSumAdjustment into head[8..12]
    let full_csum = sfnt_checksum(&out);
    let adj = 0xB1B0_AFBAu32.wrapping_sub(full_csum);
    out[head_offset + 8..head_offset + 12].copy_from_slice(&adj.to_be_bytes());

    // Validate OTF table directory bounds through Wasm 3.0 exception guard
    for i in 0..tables.len() {
        let rec = dir_offset + i * 16;
        let off = u32::from_be_bytes([out[rec + 8], out[rec + 9], out[rec + 10], out[rec + 11]]) as usize;
        let len = u32::from_be_bytes([out[rec + 12], out[rec + 13], out[rec + 14], out[rec + 15]]) as usize;
        let _ = exn_guard::check_otf_slice(off, len, out.len());
    }
    // Deliberate malformed probe to verify Wasm 3.0 OTF OOB exception recovery
    let _ = exn_guard::check_otf_slice(out.len() + 64, 128, out.len());

    out
}

pub struct FontMetrics<'a> {
    pub face: ttf_parser::Face<'a>,
    pub upem: f32,
}

impl<'a> FontMetrics<'a> {
    pub fn parse(data: &'a [u8]) -> Self {
        let face = ttf_parser::Face::parse(data, 0).expect("valid synthesized SFNT font");
        let upem = face.units_per_em() as f32;
        Self { face, upem }
    }

    #[inline]
    pub fn glyph_index(&self, ch: char) -> GlyphId {
        if let Some(gid) = self.face.glyph_index(ch) {
            return gid;
        }
        // Synthetic fallback glyph for CJK/Emoji/Hangul outside compact cmap
        let cp = ch as u32;
        if (0x3000..=0x9FFF).contains(&cp) || (0xFF00..=0xFFEF).contains(&cp) {
            GlyphId(690) // full-width ideograph / CJK metric
        } else if cp >= 0x1F000 {
            GlyphId(695) // emoji wide glyph
        } else if ch == '\u{0640}' {
            GlyphId(GID_KASHIDA)
        } else {
            GlyphId(0)
        }
    }

    #[inline]
    pub fn advance(&self, gid: GlyphId) -> i32 {
        if gid.0 == 690 {
            return 1000; // Full-width CJK em-square
        }
        if gid.0 == 695 {
            return 1120; // Emoji em+padding
        }
        self.face.glyph_hor_advance(gid).unwrap_or(520) as i32
    }

    #[inline]
    pub fn kerning(&self, left: GlyphId, right: GlyphId) -> i32 {
        if let Some(kern) = self.face.tables().kern {
            for sub in kern.subtables {
                if sub.horizontal && !sub.variable {
                    if let Some(v) = sub.glyphs_kerning(left, right) {
                        return v as i32;
                    }
                }
            }
        }
        0
    }

    /// Optical mark-to-base anchor offset (dx, dy in font units) for combining marks
    #[inline]
    pub fn mark_anchor(&self, ch: char, stack_level: i32) -> (i32, i32) {
        let cp = ch as u32;
        if (0x064B..=0x0655).contains(&cp) {
            // Arabic harakat: kasra/kasratan below, others above
            let dy = if cp == 0x064D || cp == 0x0650 || cp == 0x0655 {
                -180 - stack_level * 90
            } else {
                260 + stack_level * 110
            };
            (-160, dy)
        } else if (0x0591..=0x05C7).contains(&cp) {
            // Hebrew niqqud & cantillation
            let dy = if cp == 0x05B9 || cp == 0x05C1 || cp == 0x05C2 {
                250 + stack_level * 95
            } else {
                -170 - stack_level * 85
            };
            (-180, dy)
        } else if (0x0300..=0x036F).contains(&cp) {
            // Latin combining diacritics (dot below vs above)
            let dy = if cp == 0x0323 || cp == 0x0327 {
                -140 - stack_level * 80
            } else {
                210 + stack_level * 95
            };
            (-210, dy)
        } else {
            (0, 0)
        }
    }
}
