use crate::bidi_itemizer::{BreakKind, ItemizedParagraph};
use crate::shaper::{ShapedGlyph, ShapedRun, FLAG_KASHIDA, FLAG_SPACE};

#[derive(Clone, Debug)]
pub struct PositionedGlyph {
    pub glyph_id: u16,
    pub cluster_idx: u32,
    pub bidi_level: u8,
    pub x_26_6: i32,
    pub y_26_6: i32,
    pub advance_26_6: i32,
}

#[derive(Clone, Debug)]
pub struct LaidOutLine {
    pub line_idx: usize,
    pub cluster_start: usize,
    pub cluster_end: usize,
    pub width_26_6: i32,
    pub badness: i64,
    pub glyphs: Vec<PositionedGlyph>,
}

/// Computes Knuth-Plass optimal line breaks over UAX #14 break opportunities,
/// then applies UAX #9 L1-L4 per-line visual bidi reordering and multilingual justification.
pub fn layout_paragraph_lines(
    para: &ItemizedParagraph,
    shaped_runs: &[ShapedRun],
    max_width_pt: f32,
    line_height_26_6: i32,
    justify: bool,
) -> Vec<LaidOutLine> {
    let n_clusters = para.clusters.len();
    if n_clusters == 0 {
        return Vec::new();
    }

    // Aggregate shaped glyphs per cluster so line-break widths are exact
    let mut cluster_adv = vec![0i32; n_clusters];
    let mut cluster_glyphs: Vec<Vec<ShapedGlyph>> = vec![Vec::new(); n_clusters];
    for sr in shaped_runs {
        for &g in &sr.glyphs {
            let ci = g.cluster_idx as usize;
            if ci < n_clusters {
                cluster_adv[ci] += g.x_advance_26_6;
                cluster_glyphs[ci].push(g);
            }
        }
    }

    // Prefix sums of cluster advances in 26.6 subpixels
    let mut prefix_w = vec![0i64; n_clusters + 1];
    for i in 0..n_clusters {
        prefix_w[i + 1] = prefix_w[i] + cluster_adv[i] as i64;
    }

    // Collect valid UAX #14 break points (cluster boundary indices)
    let mut breaks = Vec::with_capacity(n_clusters / 4 + 2);
    breaks.push(0usize);
    for (i, cl) in para.clusters.iter().enumerate() {
        if cl.break_after != BreakKind::None || i + 1 == n_clusters {
            breaks.push(i + 1);
        }
    }
    breaks.dedup();

    let max_w_26_6 = (max_width_pt * 64.0) as i64;
    let m = breaks.len();

    // Knuth-Plass DP: minimize cumulative line badness + raggedness penalty
    const INF: i64 = 1_000_000_000_000_000;
    let mut dp = vec![INF; m];
    let mut prev = vec![0usize; m];
    let mut line_bad = vec![0i64; m];
    dp[0] = 0;

    for j in 1..m {
        let end_cl = breaks[j];
        let is_last = j + 1 == m;
        let must_break_before = j >= 2 && para.clusters[breaks[j - 1] - 1].break_after == BreakKind::Mandatory;

        // Trim trailing whitespace advance for line-width measurement (UAX #9 L1)
        let mut eff_end = end_cl;
        while eff_end > 0 && para.clusters[eff_end - 1].is_whitespace {
            eff_end -= 1;
        }

        let mut found_feasible = false;
        let mut best_cost = INF;
        let mut best_i = j - 1;
        let mut best_bad = 0i64;

        let mut i = j;
        while i > 0 {
            i -= 1;
            let start_cl = breaks[i];
            if must_break_before && i < j - 1 {
                break;
            }
            if dp[i] >= INF {
                continue;
            }
            let line_w = if eff_end > start_cl {
                prefix_w[eff_end] - prefix_w[start_cl]
            } else {
                0
            };

            if line_w <= max_w_26_6 {
                found_feasible = true;
                let slack = max_w_26_6 - line_w;
                let ratio_q8 = if max_w_26_6 > 0 {
                    (slack * 256) / max_w_26_6
                } else {
                    0
                };
                // Last line in paragraph is allowed to be short without heavy penalty
                let badness = if is_last {
                    (ratio_q8 * ratio_q8) >> 5
                } else {
                    let r3 = (ratio_q8 * ratio_q8 * ratio_q8) >> 10;
                    r3 + 100
                };
                let cost = dp[i].saturating_add(badness);
                if cost < best_cost {
                    best_cost = cost;
                    best_i = i;
                    best_bad = badness;
                }
            } else {
                // Emergency overflow fallback if a single unbreakable token exceeds max_w_26_6
                if !found_feasible && i == j - 1 {
                    let over = line_w - max_w_26_6;
                    let badness = 50_000 + over;
                    best_cost = dp[i].saturating_add(badness);
                    best_i = i;
                    best_bad = badness;
                }
                break;
            }
        }

        dp[j] = best_cost;
        prev[j] = best_i;
        line_bad[j] = best_bad;
    }

    // Backtrack optimal break sequence
    let mut ranges = Vec::new();
    let mut cur = m - 1;
    while cur > 0 {
        let p = prev[cur];
        ranges.push((breaks[p], breaks[cur], line_bad[cur]));
        cur = p;
    }
    ranges.reverse();

    // Emit visually reordered (UAX #9 L2) and justified lines
    let mut lines = Vec::with_capacity(ranges.len());
    let num_lines = ranges.len();

    for (line_idx, &(cl_start, cl_end, badness)) in ranges.iter().enumerate() {
        let is_last_line = line_idx + 1 == num_lines;

        // UAX #9 L1: reset trailing whitespace bidi levels to paragraph base level
        let mut line_levels: Vec<u8> = (cl_start..cl_end)
            .map(|ci| para.clusters[ci].bidi_level)
            .collect();
        let base_lvl = para.base_level.number();
        let mut t = line_levels.len();
        while t > 0 && para.clusters[cl_start + t - 1].is_whitespace {
            line_levels[t - 1] = base_lvl;
            t -= 1;
        }

        // UAX #9 L2: reverse contiguous runs from max_level down to lowest odd level
        let mut visual_order: Vec<usize> = (0..(cl_end - cl_start)).collect();
        let max_lvl = line_levels.iter().copied().max().unwrap_or(0);
        let min_odd = line_levels
            .iter()
            .copied()
            .filter(|&l| (l & 1) != 0)
            .min()
            .unwrap_or(max_lvl + 1);

        if max_lvl >= min_odd {
            for lvl in (min_odd..=max_lvl).rev() {
                let mut s = 0usize;
                while s < visual_order.len() {
                    if line_levels[visual_order[s]] >= lvl {
                        let start = s;
                        while s < visual_order.len() && line_levels[visual_order[s]] >= lvl {
                            s += 1;
                        }
                        visual_order[start..s].reverse();
                    } else {
                        s += 1;
                    }
                }
            }
        }

        // Collect visual glyphs (reversing glyphs inside RTL clusters/runs)
        let mut vis_glyphs: Vec<ShapedGlyph> = Vec::new();
        let mut raw_width = 0i32;
        let mut stretch_slots = 0i32;

        for &rel_ci in &visual_order {
            let ci = cl_start + rel_ci;
            let lvl = line_levels[rel_ci];
            let gs = &cluster_glyphs[ci];
            if (lvl & 1) != 0 && gs.len() > 1 {
                for &g in gs.iter().rev() {
                    raw_width += g.x_advance_26_6;
                    if (g.flags & (FLAG_SPACE | FLAG_KASHIDA)) != 0 || para.clusters[ci].is_cjk {
                        stretch_slots += 1;
                    }
                    vis_glyphs.push(g);
                }
            } else {
                for &g in gs {
                    raw_width += g.x_advance_26_6;
                    if (g.flags & (FLAG_SPACE | FLAG_KASHIDA)) != 0 || para.clusters[ci].is_cjk {
                        stretch_slots += 1;
                    }
                    vis_glyphs.push(g);
                }
            }
        }

        // Justification: distribute slack across spaces, Arabic kashida points, or CJK slots
        let extra_per_slot = if justify && !is_last_line && stretch_slots > 0 && (raw_width as i64) < max_w_26_6 {
            let slack = (max_w_26_6 - raw_width as i64).min(max_w_26_6 / 3);
            (slack / stretch_slots as i64) as i32
        } else {
            0
        };

        let baseline_y = (line_idx as i32 + 1) * line_height_26_6;
        let mut pen_x = 0i32;
        let mut positioned = Vec::with_capacity(vis_glyphs.len());

        for g in vis_glyphs {
            let mut adv = g.x_advance_26_6;
            if extra_per_slot > 0
                && ((g.flags & (FLAG_SPACE | FLAG_KASHIDA)) != 0
                    || para.clusters[g.cluster_idx as usize].is_cjk)
            {
                adv += extra_per_slot;
            }
            positioned.push(PositionedGlyph {
                glyph_id: g.glyph_id,
                cluster_idx: g.cluster_idx,
                bidi_level: g.bidi_level,
                x_26_6: pen_x + g.x_offset_26_6,
                y_26_6: baseline_y + g.y_offset_26_6,
                advance_26_6: adv,
            });
            pen_x += adv;
        }

        lines.push(LaidOutLine {
            line_idx,
            cluster_start: cl_start,
            cluster_end: cl_end,
            width_26_6: pen_x,
            badness,
            glyphs: positioned,
        });
    }

    lines
}

/// Binary-search caret hit-testing along a visually ordered line:
/// maps a target visual X coordinate (26.6 subpixels) back to logical cluster index.
pub fn hit_test_line(line: &LaidOutLine, target_x_26_6: i32) -> u32 {
    if line.glyphs.is_empty() {
        return line.cluster_start as u32;
    }
    let mut lo = 0usize;
    let mut hi = line.glyphs.len();
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        let g = &line.glyphs[mid];
        let mid_x = g.x_26_6 + (g.advance_26_6 >> 1);
        if mid_x < target_x_26_6 {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    let idx = lo.min(line.glyphs.len() - 1);
    line.glyphs[idx].cluster_idx
}
