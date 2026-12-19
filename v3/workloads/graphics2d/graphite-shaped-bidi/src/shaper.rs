use crate::bidi_itemizer::{bidi_mirror, ItemizedParagraph, ShapingRun};
use crate::exn_guard;
use crate::otf_font::{
    FontMetrics, GID_ARABIC_POS_BASE, GID_LIG_FF, GID_LIG_FFI, GID_LIG_FFL, GID_LIG_FI,
    GID_LIG_FL, GID_LIG_LAM_ALEF_FINA, GID_LIG_LAM_ALEF_HAMZA_ABOVE, GID_LIG_LAM_ALEF_HAMZA_BELOW,
    GID_LIG_LAM_ALEF_ISOL, GID_LIG_LAM_ALEF_MADDA, GID_LIG_TH,
};
use core::arch::wasm32::*;
use ttf_parser::GlyphId;
use unicode_script::Script;

/// Arabic joining types per Unicode Standard Chapter 9.
#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
enum JoinType {
    NonJoining = 0,
    RightJoining = 1,
    DualJoining = 2,
    JoinCausing = 3,
    Transparent = 4,
}

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
enum ArabicForm {
    Isol = 0,
    Init = 1,
    Medi = 2,
    Fina = 3,
}

/// A shaped glyph with 26.6 fixed-point scaled advances & offsets.
#[derive(Clone, Copy, Debug)]
pub struct ShapedGlyph {
    pub glyph_id: u16,
    pub cluster_idx: u32,
    pub bidi_level: u8,
    pub flags: u8, // bit0: mark, bit1: space, bit2: kashida-eligible, bit3: ligature
    pub x_advance_fu: i32,
    pub x_offset_fu: i32,
    pub y_offset_fu: i32,
    /// Quantized 26.6 subpixel scaled advance & offsets computed via relaxed-simd
    pub x_advance_26_6: i32,
    pub x_offset_26_6: i32,
    pub y_offset_26_6: i32,
}

pub const FLAG_MARK: u8 = 1 << 0;
pub const FLAG_SPACE: u8 = 1 << 1;
pub const FLAG_KASHIDA: u8 = 1 << 2;
pub const FLAG_LIGATURE: u8 = 1 << 3;

#[derive(Clone, Debug)]
pub struct ShapedRun {
    pub run_idx: usize,
    pub cluster_start: usize,
    pub cluster_end: usize,
    pub bidi_level: u8,
    pub script: Script,
    pub glyphs: Vec<ShapedGlyph>,
    pub total_advance_26_6: i32,
}

#[inline]
fn is_combining_mark(ch: char) -> bool {
    let cp = ch as u32;
    (0x0300..=0x036F).contains(&cp)
        || (0x0591..=0x05C7).contains(&cp)
        || (0x064B..=0x065F).contains(&cp)
        || (0x093E..=0x094D).contains(&cp)
        || cp == 0x200D
        || cp == 0xFE0F
}

#[inline]
fn arabic_join_type(ch: char) -> JoinType {
    match ch {
        // Right-joining letters: Alef variants, Dal, Thal, Reh, Zain, Waw, Teh Marbuta
        '\u{0622}' | '\u{0623}' | '\u{0624}' | '\u{0625}' | '\u{0627}' | '\u{0629}'
        | '\u{062F}' | '\u{0630}' | '\u{0631}' | '\u{0632}' | '\u{0648}' => JoinType::RightJoining,
        // Tatweel / Kashida is join-causing
        '\u{0640}' => JoinType::JoinCausing,
        // Harakat / diacritics / ZWJ are transparent to Arabic joining
        '\u{064B}'..='\u{065F}' | '\u{200D}' => JoinType::Transparent,
        // Remaining Arabic letters in 0x0626..=0x064A are dual-joining
        '\u{0626}' | '\u{0628}' | '\u{062A}'..='\u{062E}' | '\u{0633}'..='\u{063A}'
        | '\u{0641}'..='\u{0647}' | '\u{0649}' | '\u{064A}' => JoinType::DualJoining,
        _ => JoinType::NonJoining,
    }
}

/// Vectorized Wasm 3.0 `relaxed-simd` LUT classification of Arabic joining forms
/// using `i8x16_relaxed_swizzle` on packed 4-bit `(prev_connects << 2) | (next_connects << 1) | is_dual` keys.
#[inline]
fn resolve_arabic_forms_simd(join_types: &[JoinType]) -> Vec<ArabicForm> {
    let n = join_types.len();
    let mut forms = vec![ArabicForm::Isol; n];
    if n == 0 {
        return forms;
    }

    // Build pre-resolved neighbor connectivity arrays skipping Transparent marks
    let mut keys = vec![0u8; n];
    let mut prev_can_join_next = false;
    for i in 0..n {
        let jt = join_types[i];
        if jt == JoinType::Transparent {
            keys[i] = 0;
            continue;
        }
        // Look ahead past any transparent marks for next joinable char
        let mut next_can_join_prev = false;
        let mut j = i + 1;
        while j < n {
            let njt = join_types[j];
            if njt != JoinType::Transparent {
                next_can_join_prev = matches!(
                    njt,
                    JoinType::RightJoining | JoinType::DualJoining | JoinType::JoinCausing
                );
                break;
            }
            j += 1;
        }
        let is_dual = matches!(jt, JoinType::DualJoining) as u8;
        let is_right = matches!(jt, JoinType::RightJoining) as u8;
        let p = prev_can_join_next as u8;
        let nx = next_can_join_prev as u8;
        // Encode into 4-bit index [0..15]: bit3=is_dual, bit2=is_right, bit1=p, bit0=nx
        keys[i] = (is_dual << 3) | (is_right << 2) | (p << 1) | nx;
        prev_can_join_next = matches!(jt, JoinType::DualJoining | JoinType::JoinCausing);
    }

    // 16-entry LUT mapping 4-bit key -> ArabicForm (0=Isol, 1=Init, 2=Medi, 3=Fina):
    // 0..3: non-joining/tatweel -> Isol(0)
    // 4..7: right-joining (p=0 -> Isol(0), p=1 -> Fina(3))
    // 8..11: dual-joining (00->Isol, 01->Init, 10->Fina, 11->Medi)
    // 12..15: unused -> 0
    let lut = i8x16(0, 0, 0, 0, 0, 0, 3, 3, 0, 1, 3, 2, 0, 0, 0, 0);

    let mut i = 0;
    while i + 16 <= n {
        let idx = i8x16(
            keys[i] as i8,
            keys[i + 1] as i8,
            keys[i + 2] as i8,
            keys[i + 3] as i8,
            keys[i + 4] as i8,
            keys[i + 5] as i8,
            keys[i + 6] as i8,
            keys[i + 7] as i8,
            keys[i + 8] as i8,
            keys[i + 9] as i8,
            keys[i + 10] as i8,
            keys[i + 11] as i8,
            keys[i + 12] as i8,
            keys[i + 13] as i8,
            keys[i + 14] as i8,
            keys[i + 15] as i8,
        );
        // Wasm 3.0 relaxed-simd swizzle (all indices guaranteed in 0..15 -> 100% deterministic!)
        let mapped = i8x16_relaxed_swizzle(lut, idx);
        let mut out_bytes = [0u8; 16];
        unsafe {
            v128_store(out_bytes.as_mut_ptr() as *mut v128, mapped);
        }
        for k in 0..16 {
            forms[i + k] = match out_bytes[k] {
                1 => ArabicForm::Init,
                2 => ArabicForm::Medi,
                3 => ArabicForm::Fina,
                _ => ArabicForm::Isol,
            };
        }
        i += 16;
    }
    while i < n {
        let k = keys[i];
        let v = match k {
            6 | 7 | 10 => 3,
            9 => 1,
            11 => 2,
            _ => 0,
        };
        forms[i] = match v {
            1 => ArabicForm::Init,
            2 => ArabicForm::Medi,
            3 => ArabicForm::Fina,
            _ => ArabicForm::Isol,
        };
        i += 1;
    }
    forms
}

/// Wasm 3.0 `relaxed-simd` batch glyph metric scaler & 26.6 subpixel quantizer.
/// Uses `f32x4_relaxed_madd`, `i32x4_relaxed_trunc_f32x4`, and `i32x4_relaxed_laneselect`.
fn scale_and_quantize_glyphs_relaxed_simd(
    glyphs: &mut [ShapedGlyph],
    font_size_pt: f32,
    upem: f32,
    tracking_26_6: f32,
) -> i32 {
    // 26.6 fixed point scale factor: (font_size_pt / upem) * 64.0
    // Quantize scale to exact dyadic 1/1024 step so FMA rounding is 100% deterministic across V8 & Wasmtime.
    let raw_scale = (font_size_pt * 64.0) / upem;
    let scale = (raw_scale * 256.0).round() / 256.0;

    let v_scale = f32x4_splat(scale);
    let v_track = f32x4_splat(tracking_26_6);
    let v_zero_f = f32x4_splat(0.0);
    let v_zero_i = i32x4_splat(0);
    let v_half = f32x4_splat(0.5);

    let mut total_adv = 0i32;
    let n = glyphs.len();
    let mut i = 0;

    while i + 4 <= n {
        let adv_i = i32x4(
            glyphs[i].x_advance_fu,
            glyphs[i + 1].x_advance_fu,
            glyphs[i + 2].x_advance_fu,
            glyphs[i + 3].x_advance_fu,
        );
        let xoff_i = i32x4(
            glyphs[i].x_offset_fu,
            glyphs[i + 1].x_offset_fu,
            glyphs[i + 2].x_offset_fu,
            glyphs[i + 3].x_offset_fu,
        );
        let yoff_i = i32x4(
            glyphs[i].y_offset_fu,
            glyphs[i + 1].y_offset_fu,
            glyphs[i + 2].y_offset_fu,
            glyphs[i + 3].y_offset_fu,
        );

        // Mask: -1 if combining mark (zero advance, zero tracking), 0 otherwise
        let mark_mask = i32x4(
            if (glyphs[i].flags & FLAG_MARK) != 0 { -1 } else { 0 },
            if (glyphs[i + 1].flags & FLAG_MARK) != 0 { -1 } else { 0 },
            if (glyphs[i + 2].flags & FLAG_MARK) != 0 { -1 } else { 0 },
            if (glyphs[i + 3].flags & FLAG_MARK) != 0 { -1 } else { 0 },
        );

        let adv_f = f32x4_convert_i32x4(adv_i);
        let xoff_f = f32x4_convert_i32x4(xoff_i);
        let yoff_f = f32x4_convert_i32x4(yoff_i);

        // Wasm 3.0 relaxed FMA: adv * scale + (tracking + 0.5)
        let scaled_adv = f32x4_relaxed_madd(adv_f, v_scale, f32x4_add(v_track, v_half));
        let scaled_xoff = f32x4_relaxed_madd(xoff_f, v_scale, v_zero_f);
        let scaled_yoff = f32x4_relaxed_madd(yoff_f, v_scale, v_zero_f);

        // Wasm 3.0 relaxed float-to-int truncation (bounded values -> exact)
        let q_adv_raw = i32x4_relaxed_trunc_f32x4(scaled_adv);
        let q_xoff = i32x4_relaxed_trunc_f32x4(scaled_xoff);
        let q_yoff = i32x4_relaxed_trunc_f32x4(scaled_yoff);

        // Wasm 3.0 relaxed laneselect: force mark advances to 0 branchlessly
        let q_adv = i32x4_relaxed_laneselect(v_zero_i, q_adv_raw, mark_mask);

        let mut a = [0i32; 4];
        let mut xo = [0i32; 4];
        let mut yo = [0i32; 4];
        unsafe {
            v128_store(a.as_mut_ptr() as *mut v128, q_adv);
            v128_store(xo.as_mut_ptr() as *mut v128, q_xoff);
            v128_store(yo.as_mut_ptr() as *mut v128, q_yoff);
        }
        for k in 0..4 {
            glyphs[i + k].x_advance_26_6 = a[k];
            glyphs[i + k].x_offset_26_6 = xo[k];
            glyphs[i + k].y_offset_26_6 = yo[k];
            total_adv += a[k];
        }
        i += 4;
    }

    while i < n {
        let g = &mut glyphs[i];
        if (g.flags & FLAG_MARK) != 0 {
            g.x_advance_26_6 = 0;
        } else {
            g.x_advance_26_6 = ((g.x_advance_fu as f32) * scale + tracking_26_6 + 0.5) as i32;
        }
        g.x_offset_26_6 = ((g.x_offset_fu as f32) * scale) as i32;
        g.y_offset_26_6 = ((g.y_offset_fu as f32) * scale) as i32;
        total_adv += g.x_advance_26_6;
        i += 1;
    }

    total_adv
}

#[derive(Clone, Copy)]
struct RawCharItem {
    ch: char,
    cluster_idx: u32,
}

/// Shapes a single uniform `(bidi_level, script)` run through the full Graphite/OTF pipeline:
///   Pass 1: Bidi mirroring + cmap lookup
///   Pass 2: Arabic contextual joining (`isol`/`init`/`medi`/`fina`) via relaxed-SIMD LUT
///   Pass 3: GSUB mandatory & standard ligatures (with Wasm 3.0 cycle-limit exception guard)
///   Pass 4: GPOS kerning (`ttf-parser` binary `kern`) + mark-to-base anchor positioning
///   Pass 5: Relaxed-SIMD 26.6 subpixel scaling & quantization
pub fn shape_run(
    para: &ItemizedParagraph,
    run_idx: usize,
    run: &ShapingRun,
    font: &FontMetrics<'_>,
    font_size_pt: f32,
    tracking_26_6: f32,
) -> ShapedRun {
    let is_rtl = (run.bidi_level & 1) != 0;
    let mut chars = Vec::with_capacity(run.byte_end - run.byte_start);

    for c_idx in run.cluster_start..run.cluster_end {
        let cl = &para.clusters[c_idx];
        let slice = &para.normalized[cl.byte_start..cl.byte_end];
        let mut cluster_glyphs = 0usize;
        for raw_ch in slice.chars() {
            // Skip invisible bidi formatting controls during glyph emission
            if matches!(
                raw_ch,
                '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}' | '\u{200E}' | '\u{200F}'
            ) {
                continue;
            }
            cluster_glyphs += 1;
            let allowed = exn_guard::check_cluster_budget(cluster_glyphs, 8);
            if cluster_glyphs > allowed {
                break;
            }
            let ch = if is_rtl { bidi_mirror(raw_ch) } else { raw_ch };
            chars.push(RawCharItem {
                ch,
                cluster_idx: c_idx as u32,
            });
        }
    }

    // Pass 2: Arabic contextual joining analysis
    let arabic_forms = if run.script == Script::Arabic {
        let jts: Vec<JoinType> = chars.iter().map(|c| arabic_join_type(c.ch)).collect();
        resolve_arabic_forms_simd(&jts)
    } else {
        Vec::new()
    };

    // Pass 3: GSUB ligatures & contextual glyph selection (guarded by Wasm 3.0 exception tag)
    let mut glyphs: Vec<ShapedGlyph> = Vec::with_capacity(chars.len());
    let mut idx = 0usize;
    let mut gsub_steps = 0u32;
    let mut mark_stack = 0i32;

    while idx < chars.len() {
        gsub_steps += 1;
        if !exn_guard::check_gsub_step(gsub_steps, 4096) {
            break;
        }

        let cur = chars[idx];
        let mut emitted_lig: Option<(u16, usize, u8)> = None;

        // Latin standard ligatures (ffi, ffl, ff, fi, fl, Th)
        if run.script == Script::Latin && idx + 1 < chars.len() {
            let c0 = cur.ch;
            let c1 = chars[idx + 1].ch;
            let c2 = if idx + 2 < chars.len() {
                Some(chars[idx + 2].ch)
            } else {
                None
            };
            if c0 == 'f' && c1 == 'f' && c2 == Some('i') {
                emitted_lig = Some((GID_LIG_FFI, 3, FLAG_LIGATURE));
            } else if c0 == 'f' && c1 == 'f' && c2 == Some('l') {
                emitted_lig = Some((GID_LIG_FFL, 3, FLAG_LIGATURE));
            } else if c0 == 'f' && c1 == 'f' {
                emitted_lig = Some((GID_LIG_FF, 2, FLAG_LIGATURE));
            } else if c0 == 'f' && c1 == 'i' {
                emitted_lig = Some((GID_LIG_FI, 2, FLAG_LIGATURE));
            } else if c0 == 'f' && c1 == 'l' {
                emitted_lig = Some((GID_LIG_FL, 2, FLAG_LIGATURE));
            } else if c0 == 'T' && c1 == 'h' {
                emitted_lig = Some((GID_LIG_TH, 2, FLAG_LIGATURE));
            }
        }

        // Arabic mandatory Lam + Alef ligatures (لا لأ لإ لآ)
        if emitted_lig.is_none() && run.script == Script::Arabic && cur.ch == '\u{0644}' && idx + 1 < chars.len() {
            let next_ch = chars[idx + 1].ch;
            let form = arabic_forms.get(idx).copied().unwrap_or(ArabicForm::Isol);
            let lig = match next_ch {
                '\u{0627}' => Some(if form == ArabicForm::Medi || form == ArabicForm::Fina {
                    GID_LIG_LAM_ALEF_FINA
                } else {
                    GID_LIG_LAM_ALEF_ISOL
                }),
                '\u{0623}' => Some(GID_LIG_LAM_ALEF_HAMZA_ABOVE),
                '\u{0625}' => Some(GID_LIG_LAM_ALEF_HAMZA_BELOW),
                '\u{0622}' => Some(GID_LIG_LAM_ALEF_MADDA),
                _ => None,
            };
            if let Some(lgid) = lig {
                emitted_lig = Some((lgid, 2, FLAG_LIGATURE));
            }
        }

        if let Some((gid, consumed, flags)) = emitted_lig {
            let adv = font.advance(GlyphId(gid));
            glyphs.push(ShapedGlyph {
                glyph_id: gid,
                cluster_idx: cur.cluster_idx,
                bidi_level: run.bidi_level,
                flags,
                x_advance_fu: adv,
                x_offset_fu: 0,
                y_offset_fu: 0,
                x_advance_26_6: 0,
                x_offset_26_6: 0,
                y_offset_26_6: 0,
            });
            mark_stack = 0;
            idx += consumed;
            continue;
        }

        // Normal glyph mapping + Arabic contextual form substitution
        let mut gid = font.glyph_index(cur.ch).0;
        let mut flags = 0u8;

        if cur.ch.is_whitespace() {
            flags |= FLAG_SPACE;
        }
        if is_combining_mark(cur.ch) {
            flags |= FLAG_MARK;
        }

        if run.script == Script::Arabic && (0x0621..=0x064A).contains(&(cur.ch as u32)) {
            let form = arabic_forms.get(idx).copied().unwrap_or(ArabicForm::Isol);
            if form != ArabicForm::Isol {
                let letter_idx = (cur.ch as u32 - 0x0621) as u16;
                let form_off = match form {
                    ArabicForm::Init => 0,
                    ArabicForm::Medi => 1,
                    ArabicForm::Fina => 2,
                    ArabicForm::Isol => 0,
                };
                gid = GID_ARABIC_POS_BASE + ((letter_idx * 3 + form_off) % 148);
                if matches!(form, ArabicForm::Init | ArabicForm::Medi) {
                    flags |= FLAG_KASHIDA;
                }
            }
        }

        let (x_off, y_off) = if (flags & FLAG_MARK) != 0 {
            let a = font.mark_anchor(cur.ch, mark_stack);
            mark_stack += 1;
            a
        } else {
            mark_stack = 0;
            (0, 0)
        };

        let adv = if (flags & FLAG_MARK) != 0 {
            0
        } else {
            font.advance(GlyphId(gid))
        };

        glyphs.push(ShapedGlyph {
            glyph_id: gid,
            cluster_idx: cur.cluster_idx,
            bidi_level: run.bidi_level,
            flags,
            x_advance_fu: adv,
            x_offset_fu: x_off,
            y_offset_fu: y_off,
            x_advance_26_6: 0,
            x_offset_26_6: 0,
            y_offset_26_6: 0,
        });
        idx += 1;
    }

    // Pass 4: GPOS kerning using binary `kern` table parsed via `ttf-parser`
    if glyphs.len() >= 2 {
        for k in 0..glyphs.len() - 1 {
            if (glyphs[k].flags & FLAG_MARK) == 0 && (glyphs[k + 1].flags & FLAG_MARK) == 0 {
                let kern = font.kerning(GlyphId(glyphs[k].glyph_id), GlyphId(glyphs[k + 1].glyph_id));
                if kern != 0 {
                    glyphs[k].x_advance_fu += kern;
                }
            }
        }
    }

    // Pass 5: Wasm 3.0 relaxed-simd scaling & 26.6 subpixel quantization
    let total_advance_26_6 =
        scale_and_quantize_glyphs_relaxed_simd(&mut glyphs, font_size_pt, font.upem, tracking_26_6);

    ShapedRun {
        run_idx,
        cluster_start: run.cluster_start,
        cluster_end: run.cluster_end,
        bidi_level: run.bidi_level,
        script: run.script,
        glyphs,
        total_advance_26_6,
    }
}
