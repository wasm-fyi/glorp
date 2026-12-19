mod bidi_itemizer;
mod corpus;
mod exn_guard;
mod line_breaker;
mod otf_font;
mod shaper;

use bidi_itemizer::itemize_paragraph;
use corpus::{build_deep_bidi_stress_paragraph, CORPUS};
use line_breaker::{hit_test_line, layout_paragraph_lines};
use otf_font::{synthesize_otf_binary, FontMetrics};
use shaper::shape_run;

#[inline]
fn fnv_mix(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h = h.wrapping_mul(0x1000_0000_01b3);
    h
}

fn layout_and_digest(
    mut acc: u64,
    text: &str,
    base_rtl: Option<bool>,
    justify: bool,
    font: &FontMetrics<'_>,
    font_size_pt: f32,
    widths_pt: &[f32],
) -> u64 {
    let itemized = itemize_paragraph(text, base_rtl);
    acc = fnv_mix(acc, itemized.clusters.len() as u64);
    acc = fnv_mix(acc, itemized.runs.len() as u64);
    acc = fnv_mix(acc, itemized.base_level.number() as u64);
    acc = fnv_mix(acc, itemized.char_levels.len() as u64);
    acc = fnv_mix(acc, itemized.max_explicit_depth as u64);

    let shaped_runs: Vec<_> = itemized
        .runs
        .iter()
        .enumerate()
        .map(|(idx, run)| shape_run(&itemized, idx, run, font, font_size_pt, 8.0))
        .collect();

    for sr in &shaped_runs {
        acc = fnv_mix(acc, sr.run_idx as u64);
        acc = fnv_mix(acc, ((sr.cluster_start as u64) << 16) ^ (sr.cluster_end as u64));
        acc = fnv_mix(acc, ((sr.bidi_level as u64) << 8) ^ (sr.script as u64));
        acc = fnv_mix(acc, sr.glyphs.len() as u64);
        acc = fnv_mix(acc, sr.total_advance_26_6 as u32 as u64);
    }

    let line_height_26_6 = ((font_size_pt * 1.35) * 64.0) as i32;
    for &w_pt in widths_pt {
        let lines = layout_paragraph_lines(&itemized, &shaped_runs, w_pt, line_height_26_6, justify);
        acc = fnv_mix(acc, lines.len() as u64);
        for line in &lines {
            acc = fnv_mix(acc, ((line.line_idx as u64) << 32) | (line.cluster_end as u64));
            acc = fnv_mix(acc, line.width_26_6 as u32 as u64);
            acc = fnv_mix(acc, line.badness as u64);
            for g in &line.glyphs {
                let packed = ((g.glyph_id as u64) << 48)
                    | (((g.cluster_idx as u64) & 0xFFFF) << 32)
                    | (((g.x_26_6 as u32 as u64) & 0xFFFF) << 16)
                    | ((g.y_26_6 as u32 as u64) & 0xFFFF);
                acc = fnv_mix(acc, packed);
                acc = fnv_mix(acc, ((g.bidi_level as u64) << 32) | (g.advance_26_6 as u32 as u64));
            }
            // Exercise caret hit-testing at 5 visual probe points per line
            for probe in 0..5i32 {
                let x = (line.width_26_6 * probe) / 4;
                let hit_cl = hit_test_line(line, x);
                acc = fnv_mix(acc, hit_cl as u64);
            }
        }
    }
    acc
}

/// Pure, idempotent Wasm 3.0 benchmark entry point.
#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    exn_guard::reset();

    let otf_bytes = synthesize_otf_binary();
    let font = FontMetrics::parse(&otf_bytes);

    let mut acc: u64 = 0xcbf2_9ce4_8422_2325;
    acc = fnv_mix(acc, otf_bytes.len() as u64);
    acc = fnv_mix(acc, font.face.number_of_glyphs() as u64);

    // Layout all 8 multilingual paragraphs across multiple typographic scales & column widths
    let scales: &[(f32, &[f32])] = &[
        (12.0, &[180.0, 320.0, 480.0]),
        (16.0, &[220.0, 400.0]),
    ];

    for &(font_size_pt, widths) in scales {
        for case in CORPUS {
            acc = fnv_mix(acc, case.id as u64);
            acc = layout_and_digest(
                acc,
                case.text,
                case.base_rtl,
                case.justify,
                &font,
                font_size_pt,
                widths,
            );
        }
    }

    // Run deep Bidi BD2 (>125 levels) stress test exercising Wasm 3.0 exception catching
    let stress = build_deep_bidi_stress_paragraph();
    acc = layout_and_digest(acc, &stress, None, false, &font, 14.0, &[260.0]);

    // Fold Wasm 3.0 exception telemetry digest into final checksum
    acc = fnv_mix(acc, exn_guard::telemetry_digest());
    acc
}
