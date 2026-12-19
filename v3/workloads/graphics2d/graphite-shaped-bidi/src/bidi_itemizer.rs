use crate::exn_guard;
use unicode_bidi::{BidiInfo, Level};
use unicode_linebreak::{linebreaks, BreakOpportunity};
use unicode_normalization::UnicodeNormalization;
use unicode_script::{Script, UnicodeScript};
use unicode_segmentation::UnicodeSegmentation;

/// Grapheme cluster with resolved UAX #9 bidi level, UAX #24 script,
/// and UAX #14 trailing line-break opportunity.
#[derive(Clone, Debug)]
pub struct GraphemeCluster {
    pub byte_start: usize,
    pub byte_end: usize,
    pub bidi_level: u8,
    pub script: Script,
    pub break_after: BreakKind,
    pub is_whitespace: bool,
    pub is_cjk: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BreakKind {
    None,
    Allowed,
    Mandatory,
}

/// Contiguous shaping run sharing uniform (bidi_level, script).
#[derive(Clone, Debug)]
pub struct ShapingRun {
    pub cluster_start: usize,
    pub cluster_end: usize,
    pub byte_start: usize,
    pub byte_end: usize,
    pub bidi_level: u8,
    pub script: Script,
}

pub struct ItemizedParagraph {
    pub normalized: String,
    pub base_level: Level,
    pub clusters: Vec<GraphemeCluster>,
    pub runs: Vec<ShapingRun>,
    pub char_levels: Vec<Level>,
    pub max_explicit_depth: i32,
}

/// UAX #9 Bidi_Mirrored character mapping for RTL runs (Rule L4).
#[inline]
pub fn bidi_mirror(ch: char) -> char {
    match ch {
        '(' => ')',
        ')' => '(',
        '[' => ']',
        ']' => '[',
        '{' => '}',
        '}' => '{',
        '<' => '>',
        '>' => '<',
        '\u{00AB}' => '\u{00BB}', // « »
        '\u{00BB}' => '\u{00AB}',
        '\u{27E8}' => '\u{27E9}', // ⟨ ⟩
        '\u{27E9}' => '\u{27E8}',
        '\u{FF08}' => '\u{FF09}', // （ ）
        '\u{FF09}' => '\u{FF08}',
        '\u{2264}' => '\u{2265}', // ≤ ≥
        '\u{2265}' => '\u{2264}',
        _ => ch,
    }
}

/// Inspects explicit bidi formatting controls (LRE/RLE/LRO/RLO/LRI/RLI/FSI/PDF/PDI)
/// and enforces UAX #9 BD2 maximum nesting depth (125) via Wasm 3.0 exceptions.
fn scan_explicit_bidi_depths(text: &str) -> i32 {
    let mut depth = 0i32;
    let mut max_depth = 0i32;
    for ch in text.chars() {
        match ch {
            '\u{202A}' | '\u{202B}' | '\u{202D}' | '\u{202E}' | '\u{2066}' | '\u{2067}'
            | '\u{2068}' => {
                depth += 1;
                let clamped = exn_guard::check_bidi_depth(depth, 125);
                if clamped > max_depth {
                    max_depth = clamped;
                }
            }
            '\u{202C}' | '\u{2069}' => {
                if depth > 0 {
                    depth -= 1;
                }
            }
            _ => {}
        }
    }
    max_depth
}

/// Resolves Common / Inherited scripts to surrounding strong script (UAX #24 §5.1).
fn resolve_cluster_script(slice: &str, prev_script: Script) -> Script {
    for ch in slice.chars() {
        let sc = ch.script();
        if sc != Script::Common && sc != Script::Inherited && sc != Script::Unknown {
            return sc;
        }
    }
    if prev_script != Script::Unknown {
        prev_script
    } else {
        Script::Latin
    }
}

fn is_cjk_script(sc: Script) -> bool {
    matches!(sc, Script::Han | Script::Hiragana | Script::Katakana | Script::Hangul)
}

/// Runs the full Unicode front-end pipeline:
///   1. UAX #15 NFC normalization
///   2. UAX #9 explicit depth guard + full BidiInfo resolution
///   3. UAX #14 line break opportunity table
///   4. UAX #29 Extended Grapheme Cluster FSM
///   5. UAX #24 script + bidi level run itemization
pub fn itemize_paragraph(raw_text: &str, base_rtl: Option<bool>) -> ItemizedParagraph {
    let normalized: String = raw_text.nfc().collect();
    let max_explicit_depth = scan_explicit_bidi_depths(&normalized);

    let default_level = base_rtl.map(|rtl| if rtl { Level::rtl() } else { Level::ltr() });
    let bidi_info = BidiInfo::new(&normalized, default_level);
    let base_level = bidi_info
        .paragraphs
        .first()
        .map(|p| p.level)
        .unwrap_or(Level::ltr());
    let char_levels = bidi_info.levels;
    drop(bidi_info.paragraphs);

    // Build byte-indexed UAX #14 break table
    let mut break_at_byte = vec![BreakKind::None; normalized.len() + 1];
    for (byte_idx, opp) in linebreaks(&normalized) {
        if byte_idx <= normalized.len() {
            break_at_byte[byte_idx] = match opp {
                BreakOpportunity::Mandatory => BreakKind::Mandatory,
                BreakOpportunity::Allowed => BreakKind::Allowed,
            };
        }
    }

    // Build UAX #29 extended grapheme clusters
    let mut clusters = Vec::new();
    let mut prev_script = Script::Latin;
    for (byte_start, grapheme) in normalized.grapheme_indices(true) {
        let byte_end = byte_start + grapheme.len();
        let bidi_level = char_levels
            .get(byte_start)
            .map(|l| l.number())
            .unwrap_or_else(|| base_level.number());
        let script = resolve_cluster_script(grapheme, prev_script);
        prev_script = script;

        let break_after = break_at_byte.get(byte_end).copied().unwrap_or(BreakKind::None);
        let is_whitespace = grapheme.chars().all(|c| c.is_whitespace());
        let is_cjk = is_cjk_script(script);

        clusters.push(GraphemeCluster {
            byte_start,
            byte_end,
            bidi_level,
            script,
            break_after,
            is_whitespace,
            is_cjk,
        });
    }

    // Back-propagate script onto leading Common/Latin whitespace if paragraph starts RTL
    if let Some(first_strong) = clusters
        .iter()
        .find(|c| !c.is_whitespace)
        .map(|c| c.script)
    {
        for c in &mut clusters {
            if !c.is_whitespace {
                break;
            }
            c.script = first_strong;
        }
    }

    // Group adjacent clusters into uniform (bidi_level, script) shaping runs
    let mut runs = Vec::new();
    let mut i = 0usize;
    while i < clusters.len() {
        let lvl = clusters[i].bidi_level;
        let sc = clusters[i].script;
        let start = i;
        i += 1;
        while i < clusters.len() && clusters[i].bidi_level == lvl && clusters[i].script == sc {
            i += 1;
        }
        runs.push(ShapingRun {
            cluster_start: start,
            cluster_end: i,
            byte_start: clusters[start].byte_start,
            byte_end: clusters[i - 1].byte_end,
            bidi_level: lvl,
            script: sc,
        });
    }

    ItemizedParagraph {
        normalized,
        base_level,
        clusters,
        runs,
        char_levels,
        max_explicit_depth,
    }
}
