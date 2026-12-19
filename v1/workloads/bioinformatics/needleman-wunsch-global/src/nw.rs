pub const MAX_SEQ_LEN: usize = 128;
pub const DP_STRIDE: usize = MAX_SEQ_LEN + 1;
pub const DP_CELLS: usize = DP_STRIDE * DP_STRIDE;
pub const MAX_CIGAR_OPS: usize = MAX_SEQ_LEN * 2 + 4;
pub const MAX_CIGAR_BYTES: usize = MAX_SEQ_LEN * 4 + 16;

#[derive(Clone, Copy)]
pub struct ScoringScheme {
    pub match_score: i32,
    pub mismatch_score: i32,
    pub gap_score: i32,
}

#[derive(Clone, Copy, Default)]
pub struct AlignmentSummary {
    pub score: i32,
    pub cigar_len: usize,
    pub op_count: usize,
    pub matches: u32,
    pub mismatches: u32,
    pub insertions: u32,
    pub deletions: u32,
    pub valid: bool,
}

const DIR_DIAG_EQ: u8 = 0;
const DIR_DIAG_MM: u8 = 1;
const DIR_UP_INS: u8 = 2;
const DIR_LEFT_DEL: u8 = 3;

pub struct NwWorkspace {
    pub dp: [i32; DP_CELLS],
    pub dir: [u8; DP_CELLS],
    pub rev_ops: [u8; MAX_CIGAR_OPS],
    pub cigar_ascii: [u8; MAX_CIGAR_BYTES],
}

impl NwWorkspace {
    pub const fn new() -> Self {
        Self {
            dp: [0; DP_CELLS],
            dir: [0; DP_CELLS],
            rev_ops: [0; MAX_CIGAR_OPS],
            cigar_ascii: [0; MAX_CIGAR_BYTES],
        }
    }
}

#[inline]
fn write_u32_ascii(mut v: u32, out: &mut [u8], pos: &mut usize) {
    let mut digits = [0u8; 10];
    let mut d = 0usize;
    loop {
        digits[d] = b'0' + ((v % 10) as u8);
        v /= 10;
        d += 1;
        if v == 0 {
            break;
        }
    }
    while d > 0 {
        d -= 1;
        if *pos < out.len() {
            out[*pos] = digits[d];
            *pos += 1;
        }
    }
}

/// Runs Needleman-Wunsch global alignment of `query` against `reference`,
/// fills the 2D DP & traceback tables, and emits exact SAM extended CIGAR (`=`, `X`, `I`, `D`).
pub fn needleman_wunsch_align(
    ws: &mut NwWorkspace,
    query: &[u8],
    reference: &[u8],
    scoring: ScoringScheme,
) -> AlignmentSummary {
    let qlen = query.len();
    let rlen = reference.len();
    if qlen > MAX_SEQ_LEN || rlen > MAX_SEQ_LEN {
        return AlignmentSummary::default();
    }

    // Initialize borders
    ws.dp[0] = 0;
    ws.dir[0] = DIR_DIAG_EQ;
    for j in 1..=rlen {
        ws.dp[j] = (j as i32) * scoring.gap_score;
        ws.dir[j] = DIR_LEFT_DEL;
    }
    for i in 1..=qlen {
        let row = i * DP_STRIDE;
        ws.dp[row] = (i as i32) * scoring.gap_score;
        ws.dir[row] = DIR_UP_INS;
    }

    // Fill 2D DP matrix + traceback direction matrix
    for i in 1..=qlen {
        let qb = query[i - 1];
        let prev_row = (i - 1) * DP_STRIDE;
        let curr_row = i * DP_STRIDE;
        for j in 1..=rlen {
            let is_eq = qb == reference[j - 1];
            let diag = ws.dp[prev_row + (j - 1)]
                + if is_eq {
                    scoring.match_score
                } else {
                    scoring.mismatch_score
                };
            let up = ws.dp[prev_row + j] + scoring.gap_score;
            let left = ws.dp[curr_row + (j - 1)] + scoring.gap_score;

            let (best, d) = if diag >= up && diag >= left {
                (diag, if is_eq { DIR_DIAG_EQ } else { DIR_DIAG_MM })
            } else if up >= left {
                (up, DIR_UP_INS)
            } else {
                (left, DIR_LEFT_DEL)
            };
            ws.dp[curr_row + j] = best;
            ws.dir[curr_row + j] = d;
        }
    }

    let opt_score = ws.dp[qlen * DP_STRIDE + rlen];

    // Traceback from (qlen, rlen) to (0, 0)
    let mut i = qlen;
    let mut j = rlen;
    let mut n_ops = 0usize;
    let mut matches = 0u32;
    let mut mismatches = 0u32;
    let mut insertions = 0u32;
    let mut deletions = 0u32;
    let mut check_score = 0i32;

    while i > 0 || j > 0 {
        let d = ws.dir[i * DP_STRIDE + j];
        let ch = match d {
            DIR_DIAG_EQ => {
                i -= 1;
                j -= 1;
                matches += 1;
                check_score += scoring.match_score;
                b'='
            }
            DIR_DIAG_MM => {
                i -= 1;
                j -= 1;
                mismatches += 1;
                check_score += scoring.mismatch_score;
                b'X'
            }
            DIR_UP_INS => {
                i -= 1;
                insertions += 1;
                check_score += scoring.gap_score;
                b'I'
            }
            _ => {
                j -= 1;
                deletions += 1;
                check_score += scoring.gap_score;
                b'D'
            }
        };
        ws.rev_ops[n_ops] = ch;
        n_ops += 1;
    }

    // Encode run-length SAM CIGAR in forward orientation
    let mut cigar_len = 0usize;
    let mut op_runs = 0usize;
    let mut idx = n_ops;
    while idx > 0 {
        idx -= 1;
        let op = ws.rev_ops[idx];
        let mut run = 1u32;
        while idx > 0 && ws.rev_ops[idx - 1] == op {
            idx -= 1;
            run += 1;
        }
        write_u32_ascii(run, &mut ws.cigar_ascii, &mut cigar_len);
        if cigar_len < ws.cigar_ascii.len() {
            ws.cigar_ascii[cigar_len] = op;
            cigar_len += 1;
        }
        op_runs += 1;
    }

    let ref_consumed = (matches + mismatches + deletions) as usize;
    let qry_consumed = (matches + mismatches + insertions) as usize;
    let valid = (check_score == opt_score) && (ref_consumed == rlen) && (qry_consumed == qlen);

    AlignmentSummary {
        score: opt_score,
        cigar_len,
        op_count: op_runs,
        matches,
        mismatches,
        insertions,
        deletions,
        valid,
    }
}
