use alloc::vec;
use alloc::vec::Vec;

use crate::dfa::Dfa;
use crate::regex::Nfa;
use crate::solver::{CardinalityBound, CspProblem};

/// Shift symbols:
/// O (0) = Off/Rest, D (1) = Day, E (2) = Evening, N (3) = Night
const SHIFT_ALPHABET: &[u8] = b"ODEN";

fn build_shift_dfa(pattern: &str) -> Dfa {
    let nfa = Nfa::from_regex(pattern, SHIFT_ALPHABET);
    Dfa::from_nfa(&nfa)
}

fn sym_bit(ch: u8) -> u32 {
    let idx = SHIFT_ALPHABET.iter().position(|&c| c == ch).unwrap();
    1u32 << idx
}

pub fn build_suite() -> Vec<CspProblem> {
    let mut suite = Vec::new();

    // 1. Small exact-enumeration validation instance (len=8):
    //    Work blocks of 1-3 Day/Evening shifts separated by 1-2 Off days, or single Night + 2 Off
    //    Compare solver count against exhaustive 4^8 brute force!
    {
        let pat = "(O|([DE]{1,3}O{1,2})|(NOO))*";
        let dfa = build_shift_dfa(pat);
        let init_domains = vec![0b1111u32; 8];
        suite.push(CspProblem {
            seq_len: 8,
            sigma: 4,
            init_domains,
            dfas: vec![dfa],
            card_bounds: vec![
                CardinalityBound { sym: 3, min_count: 1, max_count: 2 }, // at least 1 night
            ],
            pref_costs: Vec::new(),
            max_solutions: 0, // count ALL solutions!
            optimize_cost: false,
        });
    }

    // 2. 14-day nurse shift roster with forward rotation + recovery after night blocks
    {
        // Only forward transitions: D->D/E/N/O, E->E/N/O, N->N/O, and after N+ must have O{2,}
        let pat_recovery = "([DE]|O|(N{1,2}OO))*([DE]|O|N)?";
        let pat_streak = "O*(([DEN]{2,5})O{1,3})*([DEN]{2,4})?O*";
        let mut init_domains = vec![0b1111u32; 14];
        // Pre-fix weekend/clinic requirements
        init_domains[0] = sym_bit(b'D') | sym_bit(b'E');
        init_domains[6] = sym_bit(b'O');
        init_domains[13] = sym_bit(b'O');
        init_domains[9] &= !sym_bit(b'D');

        let mut pref_costs = vec![0u32; 14 * 4];
        for day in 0..14 {
            pref_costs[day * 4 + 0] = 2; // O
            pref_costs[day * 4 + 1] = ((day * 3 + 1) % 5) as u32 + 1; // D
            pref_costs[day * 4 + 2] = ((day * 5 + 2) % 6) as u32 + 2; // E
            pref_costs[day * 4 + 3] = ((day * 7 + 3) % 7) as u32 + 4; // N
        }

        suite.push(CspProblem {
            seq_len: 14,
            sigma: 4,
            init_domains,
            dfas: vec![build_shift_dfa(pat_recovery), build_shift_dfa(pat_streak)],
            card_bounds: vec![
                CardinalityBound { sym: 0, min_count: 4, max_count: 6 },
                CardinalityBound { sym: 1, min_count: 3, max_count: 6 },
                CardinalityBound { sym: 2, min_count: 2, max_count: 5 },
                CardinalityBound { sym: 3, min_count: 2, max_count: 3 },
            ],
            pref_costs,
            max_solutions: 0, // branch & bound optimality
            optimize_cost: true,
        });
    }

    // 3. 21-day rotating 3-week schedule optimization (coupled Regular DFAs + GCC)
    {
        let pat_blocks = "(O{1,2}(D{2,4}|E{2,3}|N{2}))*O*";
        let pat_no_back_rot = "(O|D+E*|E+N*|N+O+)*";
        let mut init_domains = vec![0b1111u32; 21];
        init_domains[3] = sym_bit(b'D') | sym_bit(b'O');
        init_domains[10] = sym_bit(b'N') | sym_bit(b'O');
        init_domains[17] = sym_bit(b'E') | sym_bit(b'D');

        let mut pref_costs = vec![0u32; 21 * 4];
        for day in 0..21 {
            pref_costs[day * 4 + 0] = 1 + (day % 3) as u32;
            pref_costs[day * 4 + 1] = 3 + ((day * 5) % 4) as u32;
            pref_costs[day * 4 + 2] = 4 + ((day * 3 + 1) % 5) as u32;
            pref_costs[day * 4 + 3] = 5 + ((day * 7 + 2) % 6) as u32;
        }

        suite.push(CspProblem {
            seq_len: 21,
            sigma: 4,
            init_domains,
            dfas: vec![build_shift_dfa(pat_blocks), build_shift_dfa(pat_no_back_rot)],
            card_bounds: vec![
                CardinalityBound { sym: 0, min_count: 6, max_count: 9 },
                CardinalityBound { sym: 1, min_count: 4, max_count: 8 },
                CardinalityBound { sym: 2, min_count: 3, max_count: 7 },
                CardinalityBound { sym: 3, min_count: 2, max_count: 4 },
            ],
            pref_costs,
            max_solutions: 0,
            optimize_cost: true,
        });
    }

    // 4. 16-symbol protocol framing / packet scheduling sequence (enumeration capped at 250 solutions)
    {
        // Alphabet: O=Idle, D=Header, E=Payload, N=Checksum
        let pat_frame = "(O+(DE{2,4}N))+(O*)";
        let init_domains = vec![0b1111u32; 16];
        suite.push(CspProblem {
            seq_len: 16,
            sigma: 4,
            init_domains,
            dfas: vec![build_shift_dfa(pat_frame)],
            card_bounds: vec![
                CardinalityBound { sym: 1, min_count: 2, max_count: 3 },
                CardinalityBound { sym: 3, min_count: 2, max_count: 3 },
                CardinalityBound { sym: 2, min_count: 6, max_count: 10 },
            ],
            pref_costs: Vec::new(),
            max_solutions: 250,
            optimize_cost: false,
        });
    }

    // 5. 28-day monthly nurse roster with strict night-rest & weekly rest guarantees
    {
        let pat_month = "O{0,2}(((D|E){2,5}|(N{1,3}O))O{1,2})*((D|E){2,4})?O{0,2}";
        let mut init_domains = vec![0b1111u32; 28];
        init_domains[0] = sym_bit(b'D');
        init_domains[7] = sym_bit(b'O');
        init_domains[14] = sym_bit(b'N');
        init_domains[21] = sym_bit(b'E') | sym_bit(b'D');
        init_domains[27] = sym_bit(b'O');

        let mut pref_costs = vec![0u32; 28 * 4];
        for day in 0..28 {
            pref_costs[day * 4 + 0] = 2 + ((day * 2) % 3) as u32;
            pref_costs[day * 4 + 1] = 3 + ((day * 3 + 1) % 5) as u32;
            pref_costs[day * 4 + 2] = 4 + ((day * 5 + 2) % 5) as u32;
            pref_costs[day * 4 + 3] = 6 + ((day * 7 + 3) % 6) as u32;
        }

        suite.push(CspProblem {
            seq_len: 28,
            sigma: 4,
            init_domains,
            dfas: vec![build_shift_dfa(pat_month)],
            card_bounds: vec![
                CardinalityBound { sym: 0, min_count: 8, max_count: 14 },
                CardinalityBound { sym: 1, min_count: 5, max_count: 12 },
                CardinalityBound { sym: 2, min_count: 4, max_count: 10 },
                CardinalityBound { sym: 3, min_count: 3, max_count: 6 },
            ],
            pref_costs,
            max_solutions: 64, // find best among first 64 pruned branch-and-bound improvements
            optimize_cost: true,
        });
    }

    suite
}
