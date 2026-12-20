use crate::bidi_data::{bidi_class, bidi_mirror, bracket_pair, BidiClass};
use alloc::vec::Vec;
use smallvec::SmallVec;

const MAX_DEPTH: u8 = 125;
const MAX_BRACKET_STACK: usize = 63;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Override {
    Neutral,
    L,
    R,
}

#[derive(Clone, Copy)]
struct StatusEntry {
    level: u8,
    override_dir: Override,
    isolate: bool,
}

#[derive(Clone, Copy)]
struct LevelRun {
    start: usize,
    end: usize,
    level: u8,
}

#[derive(Clone, Copy)]
struct BracketOpen {
    pos_in_seq: usize,
    closing_cp: u32,
}

#[derive(Clone, Copy)]
struct BracketPair {
    open_pos: usize,
    close_pos: usize,
}

pub struct BidiParagraphResult {
    pub para_level: u8,
    pub levels: Vec<u8>,
    pub visual_indices: Vec<usize>,
    pub visual_codepoints: Vec<u32>,
    pub mirrored_count: u32,
    pub isolating_runs_count: u32,
}

/// P2 & P3: Determine paragraph embedding level from first strong character,
/// skipping isolate sequences bounded by matching PDIs.
fn compute_para_level(classes: &[BidiClass], start: usize, end: usize) -> u8 {
    let mut depth: u32 = 0;
    for &c in &classes[start..end] {
        if c.is_isolate_initiator() {
            depth += 1;
        } else if c == BidiClass::PDI {
            if depth > 0 {
                depth -= 1;
            } else {
                // Unmatched PDI ends an FSI slice
                break;
            }
        } else if depth == 0 {
            if c == BidiClass::L {
                return 0;
            }
            if c == BidiClass::R || c == BidiClass::AL {
                return 1;
            }
        }
    }
    0
}

fn find_matching_pdi(classes: &[BidiClass], init_idx: usize) -> Option<usize> {
    let mut depth: u32 = 1;
    let mut i = init_idx + 1;
    while i < classes.len() {
        let c = classes[i];
        if c.is_isolate_initiator() {
            depth += 1;
        } else if c == BidiClass::PDI {
            depth -= 1;
            if depth == 0 {
                return Some(i);
            }
        }
        i += 1;
    }
    None
}

fn embedding_dir(level: u8) -> BidiClass {
    if (level & 1) == 0 {
        BidiClass::L
    } else {
        BidiClass::R
    }
}

/// Resolve an isolating run sequence (W1..W7, N0..N2, I1..I2).
fn resolve_isolating_run_sequence(
    seq: &[usize],
    orig_classes: &[BidiClass],
    codepoints: &[u32],
    resolved: &mut [BidiClass],
    levels: &mut [u8],
    level: u8,
    sos: BidiClass,
    eos: BidiClass,
) {
    let n = seq.len();
    if n == 0 {
        return;
    }
    let e_dir = embedding_dir(level);

    // W1: Examine each nonspacing mark (NSM) in the isolating run sequence
    let mut prev = sos;
    for &idx in seq {
        if resolved[idx] == BidiClass::NSM {
            resolved[idx] = if prev.is_isolate_initiator() || prev == BidiClass::PDI {
                BidiClass::ON
            } else {
                prev
            };
        }
        prev = resolved[idx];
    }

    // W2: Search backward from each EN until first strong type (R, L, AL, or sos)
    let mut last_strong = sos;
    for &idx in seq {
        let c = resolved[idx];
        if matches!(c, BidiClass::L | BidiClass::R | BidiClass::AL) {
            last_strong = c;
        } else if c == BidiClass::EN && last_strong == BidiClass::AL {
            resolved[idx] = BidiClass::AN;
        }
    }

    // W3: Change all ALs to R
    for &idx in seq {
        if resolved[idx] == BidiClass::AL {
            resolved[idx] = BidiClass::R;
        }
    }

    // W4: Single ES between two EN -> EN; single CS between two EN or two AN -> EN/AN
    for i in 1..n.saturating_sub(1) {
        let cur = resolved[seq[i]];
        let prev_t = resolved[seq[i - 1]];
        let next_t = resolved[seq[i + 1]];
        if cur == BidiClass::ES && prev_t == BidiClass::EN && next_t == BidiClass::EN {
            resolved[seq[i]] = BidiClass::EN;
        } else if cur == BidiClass::CS {
            if prev_t == BidiClass::EN && next_t == BidiClass::EN {
                resolved[seq[i]] = BidiClass::EN;
            } else if prev_t == BidiClass::AN && next_t == BidiClass::AN {
                resolved[seq[i]] = BidiClass::AN;
            }
        }
    }

    // W5: Sequence of ETs adjacent to EN -> EN
    for i in 0..n {
        if resolved[seq[i]] == BidiClass::ET {
            let mut j = i;
            while j < n && resolved[seq[j]] == BidiClass::ET {
                j += 1;
            }
            let left_en = i > 0 && resolved[seq[i - 1]] == BidiClass::EN;
            let right_en = j < n && resolved[seq[j]] == BidiClass::EN;
            if left_en || right_en {
                for k in i..j {
                    resolved[seq[k]] = BidiClass::EN;
                }
            }
        }
    }

    // W6: Remaining separators and terminators -> ON
    for &idx in seq {
        if matches!(
            resolved[idx],
            BidiClass::ES | BidiClass::ET | BidiClass::CS
        ) {
            resolved[idx] = BidiClass::ON;
        }
    }

    // W7: Search backward from each EN to first strong type (L, R, or sos); if L -> L
    let mut last_strong_w7 = sos;
    for &idx in seq {
        let c = resolved[idx];
        if c == BidiClass::L || c == BidiClass::R {
            last_strong_w7 = c;
        } else if c == BidiClass::EN && last_strong_w7 == BidiClass::L {
            resolved[idx] = BidiClass::L;
        }
    }

    // N0: Paired Bracket Algorithm (BD16)
    let mut bstack: SmallVec<[BracketOpen; 16]> = SmallVec::new();
    let mut pairs: SmallVec<[BracketPair; 16]> = SmallVec::new();

    for (pos, &idx) in seq.iter().enumerate() {
        if resolved[idx] != BidiClass::ON {
            continue;
        }
        if let Some((paired_cp, is_open)) = bracket_pair(codepoints[idx]) {
            if is_open {
                if bstack.len() >= MAX_BRACKET_STACK {
                    break;
                }
                bstack.push(BracketOpen {
                    pos_in_seq: pos,
                    closing_cp: paired_cp,
                });
            } else {
                // Find top matching opening bracket (normalize canonical pair)
                let cur_cp = codepoints[idx];
                let norm_cur = if cur_cp == 0x232A { 0x3009 } else { cur_cp };
                let mut found = None;
                for s_idx in (0..bstack.len()).rev() {
                    if bstack[s_idx].closing_cp == norm_cur {
                        found = Some(s_idx);
                        break;
                    }
                }
                if let Some(s_idx) = found {
                    pairs.push(BracketPair {
                        open_pos: bstack[s_idx].pos_in_seq,
                        close_pos: pos,
                    });
                    bstack.truncate(s_idx);
                }
            }
        }
    }

    // Sort pairs by open_pos ascending (insertion sort, small N)
    for i in 1..pairs.len() {
        let key = pairs[i];
        let mut j = i;
        while j > 0 && pairs[j - 1].open_pos > key.open_pos {
            pairs[j] = pairs[j - 1];
            j -= 1;
        }
        pairs[j] = key;
    }

    for pair in pairs {
        let mut has_e = false;
        let mut has_opp = false;
        for p in (pair.open_pos + 1)..pair.close_pos {
            let t = resolved[seq[p]];
            let strong = match t {
                BidiClass::L => Some(BidiClass::L),
                BidiClass::R | BidiClass::EN | BidiClass::AN => Some(BidiClass::R),
                _ => None,
            };
            if let Some(st) = strong {
                if st == e_dir {
                    has_e = true;
                    break;
                } else {
                    has_opp = true;
                }
            }
        }

        let resolved_bracket = if has_e {
            Some(e_dir)
        } else if has_opp {
            // Check preceding strong type before open_pos in sequence (or sos)
            let mut ctx = sos;
            for p in (0..pair.open_pos).rev() {
                match resolved[seq[p]] {
                    BidiClass::L => {
                        ctx = BidiClass::L;
                        break;
                    }
                    BidiClass::R | BidiClass::EN | BidiClass::AN => {
                        ctx = BidiClass::R;
                        break;
                    }
                    _ => {}
                }
            }
            Some(ctx)
        } else {
            None
        };

        if let Some(bt) = resolved_bracket {
            resolved[seq[pair.open_pos]] = bt;
            resolved[seq[pair.close_pos]] = bt;
            // Also resolve trailing NSMs immediately following either bracket (per N0c / UAX #9)
            let mut k = pair.open_pos + 1;
            while k < n && orig_classes[seq[k]] == BidiClass::NSM {
                resolved[seq[k]] = bt;
                k += 1;
            }
            let mut m = pair.close_pos + 1;
            while m < n && orig_classes[seq[m]] == BidiClass::NSM {
                resolved[seq[m]] = bt;
                m += 1;
            }
        }
    }

    // N1 & N2: Resolve sequences of neutral/isolate types
    let mut i = 0;
    while i < n {
        if resolved[seq[i]].is_neutral_or_isolate() {
            let mut j = i;
            while j < n && resolved[seq[j]].is_neutral_or_isolate() {
                j += 1;
            }
            let left_dir = if i == 0 {
                sos
            } else {
                match resolved[seq[i - 1]] {
                    BidiClass::L => BidiClass::L,
                    BidiClass::R | BidiClass::EN | BidiClass::AN => BidiClass::R,
                    _ => e_dir,
                }
            };
            let right_dir = if j == n {
                eos
            } else {
                match resolved[seq[j]] {
                    BidiClass::L => BidiClass::L,
                    BidiClass::R | BidiClass::EN | BidiClass::AN => BidiClass::R,
                    _ => e_dir,
                }
            };
            let fill = if left_dir == right_dir {
                left_dir
            } else {
                e_dir
            };
            for k in i..j {
                resolved[seq[k]] = fill;
            }
            i = j;
        } else {
            i += 1;
        }
    }

    // I1 & I2: Assign implicit levels
    let is_even = (level & 1) == 0;
    for &idx in seq {
        let t = resolved[idx];
        if is_even {
            if t == BidiClass::R {
                levels[idx] = level + 1;
            } else if t == BidiClass::AN || t == BidiClass::EN {
                levels[idx] = level + 2;
            }
        } else if t == BidiClass::L || t == BidiClass::EN || t == BidiClass::AN {
            levels[idx] = level + 1;
        }
    }
}

pub fn run_bidi_paragraph(codepoints: &[u32], force_para_level: Option<u8>) -> BidiParagraphResult {
    let n = codepoints.len();
    let mut orig_classes: Vec<BidiClass> = Vec::with_capacity(n);
    for &cp in codepoints {
        orig_classes.push(bidi_class(cp));
    }

    let para_level = force_para_level.unwrap_or_else(|| compute_para_level(&orig_classes, 0, n));
    let mut levels = Vec::with_capacity(n);
    levels.resize(n, para_level);
    let mut resolved = orig_classes.clone();

    // X1..X8: Explicit levels and directionalities
    let mut stack: SmallVec<[StatusEntry; 32]> = SmallVec::new();
    stack.push(StatusEntry {
        level: para_level,
        override_dir: Override::Neutral,
        isolate: false,
    });
    let mut overflow_isolate: u32 = 0;
    let mut overflow_embedding: u32 = 0;
    let mut valid_isolate: u32 = 0;

    for i in 0..n {
        let cls = orig_classes[i];
        let cur = *stack.last().unwrap();

        match cls {
            BidiClass::RLE | BidiClass::LRE | BidiClass::RLO | BidiClass::LRO => {
                let is_rtl = matches!(cls, BidiClass::RLE | BidiClass::RLO);
                let new_lvl = if is_rtl {
                    (cur.level + 1) | 1
                } else {
                    (cur.level + 2) & !1
                };
                if new_lvl <= MAX_DEPTH && overflow_isolate == 0 && overflow_embedding == 0 {
                    let ov = match cls {
                        BidiClass::LRO => Override::L,
                        BidiClass::RLO => Override::R,
                        _ => Override::Neutral,
                    };
                    stack.push(StatusEntry {
                        level: new_lvl,
                        override_dir: ov,
                        isolate: false,
                    });
                } else if overflow_isolate == 0 {
                    overflow_embedding += 1;
                }
            }
            BidiClass::RLI | BidiClass::LRI | BidiClass::FSI => {
                let rtl = match cls {
                    BidiClass::RLI => true,
                    BidiClass::LRI => false,
                    _ => compute_para_level(&orig_classes, i + 1, n) == 1,
                };
                levels[i] = cur.level;
                match cur.override_dir {
                    Override::L => resolved[i] = BidiClass::L,
                    Override::R => resolved[i] = BidiClass::R,
                    Override::Neutral => {}
                }
                let new_lvl = if rtl {
                    (cur.level + 1) | 1
                } else {
                    (cur.level + 2) & !1
                };
                if new_lvl <= MAX_DEPTH && overflow_isolate == 0 && overflow_embedding == 0 {
                    valid_isolate += 1;
                    stack.push(StatusEntry {
                        level: new_lvl,
                        override_dir: Override::Neutral,
                        isolate: true,
                    });
                } else {
                    overflow_isolate += 1;
                }
            }
            BidiClass::PDI => {
                if overflow_isolate > 0 {
                    overflow_isolate -= 1;
                } else if valid_isolate > 0 {
                    overflow_embedding = 0;
                    while !stack.last().unwrap().isolate {
                        stack.pop();
                    }
                    stack.pop();
                    valid_isolate -= 1;
                }
                let top = *stack.last().unwrap();
                levels[i] = top.level;
                match top.override_dir {
                    Override::L => resolved[i] = BidiClass::L,
                    Override::R => resolved[i] = BidiClass::R,
                    Override::Neutral => {}
                }
            }
            BidiClass::PDF => {
                if overflow_isolate == 0 {
                    if overflow_embedding > 0 {
                        overflow_embedding -= 1;
                    } else if !cur.isolate && stack.len() >= 2 {
                        stack.pop();
                    }
                }
            }
            BidiClass::B => {
                levels[i] = para_level;
                stack.truncate(1);
                overflow_isolate = 0;
                overflow_embedding = 0;
                valid_isolate = 0;
            }
            BidiClass::BN => {}
            _ => {
                levels[i] = cur.level;
                match cur.override_dir {
                    Override::L => resolved[i] = BidiClass::L,
                    Override::R => resolved[i] = BidiClass::R,
                    Override::Neutral => {}
                }
            }
        }
    }

    // X9 & X10: Build level runs (excluding X9 removed characters)
    let mut runs: Vec<LevelRun> = Vec::new();
    let mut i = 0;
    while i < n {
        if orig_classes[i].is_explicit_or_bn() {
            i += 1;
            continue;
        }
        let lvl = levels[i];
        let start = i;
        let mut end = i + 1;
        while end < n {
            if orig_classes[end].is_explicit_or_bn() {
                end += 1;
                continue;
            }
            if levels[end] != lvl {
                break;
            }
            end += 1;
        }
        runs.push(LevelRun {
            start,
            end,
            level: lvl,
        });
        i = end;
    }

    // Link level runs into isolating run sequences via matching (isolate initiator -> PDI)
    let mut run_visited = Vec::with_capacity(runs.len());
    run_visited.resize(runs.len(), false);
    let mut isolating_runs_count: u32 = 0;

    for r_idx in 0..runs.len() {
        if run_visited[r_idx] {
            continue;
        }

        // Only start an isolating run sequence at a run whose first non-X9 char is NOT a matched PDI
        // (i.e. if a run starts with PDI that has a matching initiator in another run, it will be chained).
        let mut seq_runs: SmallVec<[usize; 8]> = SmallVec::new();
        seq_runs.push(r_idx);
        run_visited[r_idx] = true;

        loop {
            let cur_run = runs[*seq_runs.last().unwrap()];
            // Find last non-X9 index in cur_run
            let mut last_idx = None;
            for k in (cur_run.start..cur_run.end).rev() {
                if !orig_classes[k].is_explicit_or_bn() {
                    last_idx = Some(k);
                    break;
                }
            }
            let Some(li) = last_idx else { break };
            if !orig_classes[li].is_isolate_initiator() {
                break;
            }
            let Some(pdi_idx) = find_matching_pdi(&orig_classes, li) else {
                break;
            };
            // Find the run containing pdi_idx
            let mut next_run_opt = None;
            for (cand_i, cand_run) in runs.iter().enumerate() {
                if !run_visited[cand_i] && pdi_idx >= cand_run.start && pdi_idx < cand_run.end {
                    next_run_opt = Some(cand_i);
                    break;
                }
            }
            if let Some(nr) = next_run_opt {
                run_visited[nr] = true;
                seq_runs.push(nr);
            } else {
                break;
            }
        }

        // Flatten indices of this isolating run sequence (excluding X9 explicit/BN)
        let mut seq_indices: Vec<usize> = Vec::new();
        for &sr in &seq_runs {
            let r = runs[sr];
            for k in r.start..r.end {
                if !orig_classes[k].is_explicit_or_bn() {
                    seq_indices.push(k);
                }
            }
        }
        if seq_indices.is_empty() {
            continue;
        }

        let seq_level = runs[seq_runs[0]].level;
        // Compute sos from preceding non-X9 char before first run
        let first_idx = seq_indices[0];
        let mut prev_level = para_level;
        for k in (0..first_idx).rev() {
            if !orig_classes[k].is_explicit_or_bn() {
                prev_level = levels[k];
                break;
            }
        }
        let sos = embedding_dir(seq_level.max(prev_level));

        // Compute eos from following non-X9 char after last run (unless last char is unclosed isolate)
        let last_idx = *seq_indices.last().unwrap();
        let mut next_level = para_level;
        if !orig_classes[last_idx].is_isolate_initiator() {
            for k in (last_idx + 1)..n {
                if !orig_classes[k].is_explicit_or_bn() {
                    next_level = levels[k];
                    break;
                }
            }
        }
        let eos = embedding_dir(seq_level.max(next_level));

        resolve_isolating_run_sequence(
            &seq_indices,
            &orig_classes,
            codepoints,
            &mut resolved,
            &mut levels,
            seq_level,
            sos,
            eos,
        );
        isolating_runs_count += 1;
    }

    // L1: Reset trailing whitespace & isolates before B, S, or end of line to para_level
    let mut reset_trailing = true;
    for k in (0..n).rev() {
        let c = orig_classes[k];
        if c == BidiClass::B || c == BidiClass::S {
            levels[k] = para_level;
            reset_trailing = true;
        } else if c.is_explicit_or_bn() {
            if reset_trailing {
                levels[k] = para_level;
            }
        } else if matches!(
            c,
            BidiClass::WS | BidiClass::FSI | BidiClass::LRI | BidiClass::RLI | BidiClass::PDI
        ) {
            if reset_trailing {
                levels[k] = para_level;
            }
        } else {
            reset_trailing = false;
        }
    }

    // L2: Visual reordering (reverse contiguous sequences from max_level down to lowest odd level)
    let mut visual_indices: Vec<usize> = Vec::with_capacity(n);
    for k in 0..n {
        if !orig_classes[k].is_explicit_or_bn() {
            visual_indices.push(k);
        }
    }

    let mut max_lvl: u8 = 0;
    let mut min_odd: u8 = 255;
    for &idx in &visual_indices {
        let l = levels[idx];
        if l > max_lvl {
            max_lvl = l;
        }
        if (l & 1) == 1 && l < min_odd {
            min_odd = l;
        }
    }

    if min_odd <= max_lvl {
        let mut cur_l = max_lvl;
        while cur_l >= min_odd {
            let mut p = 0;
            while p < visual_indices.len() {
                if levels[visual_indices[p]] >= cur_l {
                    let mut q = p + 1;
                    while q < visual_indices.len() && levels[visual_indices[q]] >= cur_l {
                        q += 1;
                    }
                    visual_indices[p..q].reverse();
                    p = q;
                } else {
                    p += 1;
                }
            }
            if cur_l == 0 {
                break;
            }
            cur_l -= 1;
        }
    }

    // L4: Apply Bidi_Mirrored glyph substitution at odd resolved levels
    let mut visual_codepoints: Vec<u32> = Vec::with_capacity(visual_indices.len());
    let mut mirrored_count: u32 = 0;
    for &idx in &visual_indices {
        let cp = codepoints[idx];
        let out_cp = if (levels[idx] & 1) == 1 {
            let m = bidi_mirror(cp);
            if m != cp {
                mirrored_count += 1;
            }
            m
        } else {
            cp
        };
        visual_codepoints.push(out_cp);
    }

    BidiParagraphResult {
        para_level,
        levels,
        visual_indices,
        visual_codepoints,
        mirrored_count,
        isolating_runs_count,
    }
}
