const std = @import("std");

pub const NUM_STATES: usize = 8; // 0..3: A+, C+, G+, T+; 4..7: A-, C-, G-, T-
pub const ALPHABET: usize = 4; // 0=A, 1=C, 2=G, 3=T

// Durbin et al. (1998) Biological Sequence Analysis CpG+ dinucleotide transition table
pub const CPG_PLUS_RAW = [4][4]f64{
    .{ 0.180, 0.274, 0.426, 0.120 }, // A+ -> A+, C+, G+, T+
    .{ 0.171, 0.368, 0.274, 0.188 }, // C+ -> (high C->G = 0.274!)
    .{ 0.161, 0.339, 0.375, 0.125 }, // G+ ->
    .{ 0.079, 0.355, 0.384, 0.182 }, // T+ ->
};

// Durbin et al. (1998) CpG- (background) dinucleotide transition table
pub const CPG_MINUS_RAW = [4][4]f64{
    .{ 0.300, 0.205, 0.285, 0.210 }, // A- ->
    .{ 0.322, 0.298, 0.078, 0.302 }, // C- -> (CpG depletion: C->G = 0.078!)
    .{ 0.248, 0.246, 0.298, 0.208 }, // G- ->
    .{ 0.177, 0.239, 0.292, 0.292 }, // T- ->
};

pub const CpGModel = struct {
    log_init: [NUM_STATES]f64,
    log_trans: [NUM_STATES][NUM_STATES]f64,
    log_emit: [NUM_STATES][ALPHABET]f64,

    pub fn init(stay_plus: f64, stay_minus: f64, seq_err: f64) CpGModel {
        var m: CpGModel = undefined;

        const init_probs = [NUM_STATES]f64{
            0.05, 0.08, 0.08, 0.04, // + states (0.25 total)
            0.20, 0.17, 0.17, 0.21, // - states (0.75 total)
        };
        for (0..NUM_STATES) |s| {
            m.log_init[s] = @log(init_probs[s]);
        }

        const leave_plus = 1.0 - stay_plus;
        const leave_minus = 1.0 - stay_minus;

        for (0..4) |i| {
            var row_sum_p: f64 = 0.0;
            for (0..4) |j| row_sum_p += CPG_PLUS_RAW[i][j];
            var row_sum_m: f64 = 0.0;
            for (0..4) |j| row_sum_m += CPG_MINUS_RAW[i][j];

            for (0..4) |j| {
                // Within CpG+ -> CpG+ and CpG+ -> CpG-
                m.log_trans[i][j] = @log(stay_plus * (CPG_PLUS_RAW[i][j] / row_sum_p));
                m.log_trans[i][4 + j] = @log(leave_plus * 0.25);

                // Within CpG- -> CpG- and CpG- -> CpG+
                m.log_trans[4 + i][4 + j] = @log(stay_minus * (CPG_MINUS_RAW[i][j] / row_sum_m));
                m.log_trans[4 + i][j] = @log(leave_minus * 0.25);
            }
        }

        // State-to-base emission matrix with small sequencing-noise floor
        const match_p = 1.0 - 3.0 * seq_err;
        for (0..NUM_STATES) |s| {
            const pref = s % 4;
            for (0..ALPHABET) |b| {
                const p = if (b == pref) match_p else seq_err;
                m.log_emit[s][b] = @log(p);
            }
        }

        return m;
    }
};

pub fn isPlusState(s: u8) bool {
    return s < 4;
}
