use crate::blosum62::blosum62_x10;
use crate::genetic_code::{base_to_idx, translate_codon, translate_codon_idx, AA_STOP, AA_X};
use smallvec::SmallVec;

extern "C" {
    fn macse_eval_transition(mode: i32, prev: i32, emit: i32, syn: i32, pen: i32) -> i32;
}

const NEG_INF: i32 = -1_000_000_000;
const GAP_OPEN: i32 = 35;
const GAP_EXT: i32 = 10;
const FS_PENALTY: i32 = 45;
const STOP_EXTRA_PENALTY: i32 = 40;

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum MoveKind {
    Codon3 = 1,     // (c-1, j-3) normal 3bp codon match/mismatch
    DelCodon = 2,   // (c-1, j) full codon deletion
    InsCodon = 3,   // (c, j-3) full codon insertion
    FsDel1 = 4,     // (c-1, j-2) 1bp deletion in query (2bp aligned to codon)
    FsDel2 = 5,     // (c-1, j-1) 2bp deletion in query (1bp aligned to codon)
    FsIns1 = 6,     // (c-1, j-4) 1bp insertion in query (4bp aligned to codon)
    FsIns2 = 7,     // (c-1, j-5) 2bp insertion in query (5bp aligned to codon)
    PhaseSkip = 8,  // (0, j-1) initial 1bp/2bp phase prefix skip at start of read
}

pub struct MacseResult {
    pub score: i32,
    pub start_phase: usize,
    pub fs_1bp_events: u32,
    pub fs_2bp_events: u32,
    pub codon_indels: u32,
    pub synonymous_subs: u32,
    pub nonsyn_subs: u32,
    pub internal_stops: u32,
    pub ops_trace: SmallVec<[u8; 256]>,
}

/// Evaluate best 3-of-4 amino acid emission score when 1bp insertion occurred inside a codon.
#[inline]
fn best_4nt_codon_emit(ref_aa: u8, q: &[u8]) -> (i32, u8) {
    let mut best_sc = NEG_INF;
    let mut best_aa = AA_X;
    for skip in 0..4 {
        let (a, b, c) = match skip {
            0 => (q[1], q[2], q[3]),
            1 => (q[0], q[2], q[3]),
            2 => (q[0], q[1], q[3]),
            _ => (q[0], q[1], q[2]),
        };
        let aa = translate_codon(a, b, c);
        let mut sc = blosum62_x10(ref_aa, aa);
        if aa == AA_STOP && ref_aa != AA_STOP {
            sc -= STOP_EXTRA_PENALTY;
        }
        if sc > best_sc {
            best_sc = sc;
            best_aa = aa;
        }
    }
    (best_sc, best_aa)
}

/// Evaluate best 3-of-5 amino acid emission score when 2bp insertion occurred inside a codon.
#[inline]
fn best_5nt_codon_emit(ref_aa: u8, q: &[u8]) -> (i32, u8) {
    let mut best_sc = NEG_INF;
    let mut best_aa = AA_X;
    for s1 in 0..5 {
        for s2 in (s1 + 1)..5 {
            let mut tri = [0u8; 3];
            let mut k = 0;
            for p in 0..5 {
                if p != s1 && p != s2 {
                    tri[k] = q[p];
                    k += 1;
                }
            }
            let aa = translate_codon(tri[0], tri[1], tri[2]);
            let mut sc = blosum62_x10(ref_aa, aa);
            if aa == AA_STOP && ref_aa != AA_STOP {
                sc -= STOP_EXTRA_PENALTY;
            }
            if sc > best_sc {
                best_sc = sc;
                best_aa = aa;
            }
        }
    }
    (best_sc, best_aa)
}

/// Evaluate best codon emission when 1bp deletion left 2 query bases aligned to a codon.
#[inline]
fn best_2nt_codon_emit(ref_aa: u8, q0: u8, q1: u8) -> i32 {
    let i0 = base_to_idx(q0);
    let i1 = base_to_idx(q1);
    if i0 >= 4 || i1 >= 4 {
        return blosum62_x10(ref_aa, AA_X);
    }
    let mut best = NEG_INF;
    // Try inserting missing base at position 0, 1, or 2
    for ins in 0..4 {
        let aa0 = translate_codon_idx(ins, i0, i1);
        let aa1 = translate_codon_idx(i0, ins, i1);
        let aa2 = translate_codon_idx(i0, i1, ins);
        best = best.max(blosum62_x10(ref_aa, aa0));
        best = best.max(blosum62_x10(ref_aa, aa1));
        best = best.max(blosum62_x10(ref_aa, aa2));
    }
    best
}

pub fn align_macse_frameshift(ref_dna: &[u8], qry_dna: &[u8]) -> MacseResult {
    let m = ref_dna.len() / 3;
    let n = qry_dna.len();
    let stride = n + 1;
    let total = (m + 1) * stride;

    let mut dp_m = vec![NEG_INF; total];
    let mut dp_d = vec![NEG_INF; total];
    let mut dp_i = vec![NEG_INF; total];
    let mut bt_m = vec![0u8; total];
    let mut bt_d = vec![0u8; total];
    let mut bt_i = vec![0u8; total];

    dp_m[0] = 0;
    // Allow 1bp/2bp initial reading-frame offset penalty at row 0 (phase 0, 1, 2)
    if n >= 1 {
        dp_m[1] = -20;
        bt_m[1] = MoveKind::PhaseSkip as u8;
    }
    if n >= 2 {
        dp_m[2] = -25;
        bt_m[2] = MoveKind::PhaseSkip as u8;
    }
    for j in (3..=n).step_by(3) {
        let prev = dp_i[j - 3].max(dp_m[j - 3] - GAP_OPEN);
        let val = if j == 3 { -(GAP_OPEN + GAP_EXT) } else { prev - GAP_EXT };
        dp_i[j] = val;
        bt_i[j] = MoveKind::InsCodon as u8;
    }
    for c in 1..=m {
        let idx = c * stride;
        dp_d[idx] = -(GAP_OPEN + (c as i32) * GAP_EXT);
        bt_d[idx] = MoveKind::DelCodon as u8;
    }

    for c in 1..=m {
        let r0 = ref_dna[(c - 1) * 3];
        let r1 = ref_dna[(c - 1) * 3 + 1];
        let r2 = ref_dna[(c - 1) * 3 + 2];
        let ref_aa = translate_codon(r0, r1, r2);
        let row = c * stride;
        let prev_row = (c - 1) * stride;

        for j in 0..=n {
            // 1. Deletion of full reference codon (3bp)
            let from_m_d = dp_m[prev_row + j] - GAP_OPEN - GAP_EXT;
            let from_d_d = dp_d[prev_row + j] - GAP_EXT;
            if from_d_d >= from_m_d {
                dp_d[row + j] = from_d_d;
                bt_d[row + j] = 1; // continue D
            } else {
                dp_d[row + j] = from_m_d;
                bt_d[row + j] = 0; // open from M
            }

            // 2. Insertion of full 3bp codon in query
            if j >= 3 {
                let from_m_i = dp_m[row + j - 3] - GAP_OPEN - GAP_EXT;
                let from_i_i = dp_i[row + j - 3] - GAP_EXT;
                if from_i_i >= from_m_i {
                    dp_i[row + j] = from_i_i;
                    bt_i[row + j] = 1;
                } else {
                    dp_i[row + j] = from_m_i;
                    bt_i[row + j] = 0;
                }
            }

            // 3. Triple-phase codon match / frameshift match into dp_m[row + j]
            let mut best = dp_d[row + j];
            let mut best_mv = MoveKind::DelCodon;

            if dp_i[row + j] > best {
                best = dp_i[row + j];
                best_mv = MoveKind::InsCodon;
            }

            // 3a. Complete 3bp codon alignment (c-1, j-3) -> (c, j)
            if j >= 3 {
                let q0 = qry_dna[j - 3];
                let q1 = qry_dna[j - 2];
                let q2 = qry_dna[j - 1];
                let q_aa = translate_codon(q0, q1, q2);
                let mut emit = blosum62_x10(ref_aa, q_aa);
                if q_aa == AA_STOP && ref_aa != AA_STOP {
                    emit -= STOP_EXTRA_PENALTY;
                }
                let syn_bonus = ((q0 == r0) as i32 + (q1 == r1) as i32 + (q2 == r2) as i32) * 2;
                let prev_best = dp_m[prev_row + j - 3]
                    .max(dp_d[prev_row + j - 3])
                    .max(dp_i[prev_row + j - 3]);
                if prev_best > NEG_INF / 2 {
                    let packed = unsafe { macse_eval_transition(0, prev_best, emit, syn_bonus, 0) };
                    let cand = packed >> 2;
                    if cand > best {
                        best = cand;
                        best_mv = MoveKind::Codon3;
                    }
                }
            }

            // 3b. 1bp deletion frameshift (c-1, j-2) -> (c, j)
            if j >= 2 {
                let prev_best = dp_m[prev_row + j - 2];
                if prev_best > NEG_INF / 2 {
                    let emit = best_2nt_codon_emit(ref_aa, qry_dna[j - 2], qry_dna[j - 1]);
                    let packed = unsafe { macse_eval_transition(1, prev_best, emit, 0, FS_PENALTY) };
                    let cand = packed >> 2;
                    if cand > best {
                        best = cand;
                        best_mv = MoveKind::FsDel1;
                    }
                }
            }

            // 3c. 2bp deletion frameshift (c-1, j-1) -> (c, j)
            if j >= 1 {
                let prev_best = dp_m[prev_row + j - 1];
                if prev_best > NEG_INF / 2 {
                    let emit = 0;
                    let packed = unsafe { macse_eval_transition(2, prev_best, emit, 0, FS_PENALTY) };
                    let cand = packed >> 2;
                    if cand > best {
                        best = cand;
                        best_mv = MoveKind::FsDel2;
                    }
                }
            }

            // 3d. 1bp insertion frameshift (c-1, j-4) -> (c, j)
            if j >= 4 {
                let prev_best = dp_m[prev_row + j - 4];
                if prev_best > NEG_INF / 2 {
                    let (emit, _) = best_4nt_codon_emit(ref_aa, &qry_dna[j - 4..j]);
                    let packed = unsafe { macse_eval_transition(1, prev_best, emit, 0, FS_PENALTY) };
                    let cand = packed >> 2;
                    if cand > best {
                        best = cand;
                        best_mv = MoveKind::FsIns1;
                    }
                }
            }

            // 3e. 2bp insertion frameshift (c-1, j-5) -> (c, j)
            if j >= 5 {
                let prev_best = dp_m[prev_row + j - 5];
                if prev_best > NEG_INF / 2 {
                    let (emit, _) = best_5nt_codon_emit(ref_aa, &qry_dna[j - 5..j]);
                    let packed = unsafe { macse_eval_transition(2, prev_best, emit, 0, FS_PENALTY) };
                    let cand = packed >> 2;
                    if cand > best {
                        best = cand;
                        best_mv = MoveKind::FsIns2;
                    }
                }
            }

            dp_m[row + j] = best;
            bt_m[row + j] = best_mv as u8;
        }
    }

    // Allow 1-2bp trailing overhang in query at end of alignment
    let mut best_end_j = n;
    let mut best_score = dp_m[m * stride + n];
    for tail in 1..=2usize {
        if n >= tail {
            let cand = dp_m[m * stride + n - tail] - (tail as i32) * 15;
            if cand > best_score {
                best_score = cand;
                best_end_j = n - tail;
            }
        }
    }

    // Backtrack optimal triple-phase path
    let mut c = m;
    let mut j = best_end_j;
    let mut state = 0u8; // 0: M, 1: D, 2: I
    let mut fs1 = 0u32;
    let mut fs2 = 0u32;
    let mut indels = 0u32;
    let mut syn = 0u32;
    let mut nonsyn = 0u32;
    let mut stops = 0u32;
    let mut start_phase = 0usize;
    let mut ops_trace: SmallVec<[u8; 256]> = SmallVec::new();

    while c > 0 || j > 0 {
        let idx = c * stride + j;
        if state == 1 {
            indels += 1;
            ops_trace.push(b'D');
            let cont = bt_d[idx];
            c -= 1;
            if cont == 0 {
                state = 0;
            }
            continue;
        }
        if state == 2 {
            indels += 1;
            ops_trace.push(b'I');
            let cont = bt_i[idx];
            j -= 3;
            if cont == 0 {
                state = 0;
            }
            continue;
        }

        let mv = bt_m[idx];
        if mv == MoveKind::PhaseSkip as u8 {
            start_phase = j;
            ops_trace.push(b'P');
            j = 0;
        } else if mv == MoveKind::DelCodon as u8 {
            state = 1;
        } else if mv == MoveKind::InsCodon as u8 {
            state = 2;
        } else if mv == MoveKind::Codon3 as u8 {
            let r_aa = translate_codon(ref_dna[(c - 1) * 3], ref_dna[(c - 1) * 3 + 1], ref_dna[(c - 1) * 3 + 2]);
            let q_aa = translate_codon(qry_dna[j - 3], qry_dna[j - 2], qry_dna[j - 1]);
            let nt_diff = (ref_dna[(c - 1) * 3] != qry_dna[j - 3])
                || (ref_dna[(c - 1) * 3 + 1] != qry_dna[j - 2])
                || (ref_dna[(c - 1) * 3 + 2] != qry_dna[j - 1]);
            if q_aa == AA_STOP && r_aa != AA_STOP {
                stops += 1;
            } else if nt_diff {
                if q_aa == r_aa {
                    syn += 1;
                } else {
                    nonsyn += 1;
                }
            }
            ops_trace.push(b'M');
            c -= 1;
            j -= 3;
            let best_prev = dp_m[c * stride + j]
                .max(dp_d[c * stride + j])
                .max(dp_i[c * stride + j]);
            if dp_d[c * stride + j] == best_prev {
                state = 1;
            } else if dp_i[c * stride + j] == best_prev {
                state = 2;
            }
        } else if mv == MoveKind::FsDel1 as u8 {
            fs1 += 1;
            ops_trace.push(b'd');
            c -= 1;
            j -= 2;
        } else if mv == MoveKind::FsDel2 as u8 {
            fs2 += 1;
            ops_trace.push(b'e');
            c -= 1;
            j -= 1;
        } else if mv == MoveKind::FsIns1 as u8 {
            fs1 += 1;
            ops_trace.push(b'i');
            c -= 1;
            j -= 4;
        } else if mv == MoveKind::FsIns2 as u8 {
            fs2 += 1;
            ops_trace.push(b'j');
            c -= 1;
            j -= 5;
        } else {
            break;
        }
    }

    ops_trace.reverse();
    MacseResult {
        score: best_score,
        start_phase,
        fs_1bp_events: fs1,
        fs_2bp_events: fs2,
        codon_indels: indels,
        synonymous_subs: syn,
        nonsyn_subs: nonsyn,
        internal_stops: stops,
        ops_trace,
    }
}
