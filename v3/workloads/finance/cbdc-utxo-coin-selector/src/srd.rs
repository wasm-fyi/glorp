use crate::bnb::SelectionResult;
use crate::utxo::Utxo;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use smallvec::SmallVec;

/// Knapsack solver (1000 randomized subset approximations) + Single Random Draw (SRD) fallback
pub fn select_coins_knapsack_or_srd(
    pool: &[Utxo],
    target: i64,
    change_fee: i64,
    dust_threshold: i64,
    seed: u64,
) -> Option<SelectionResult> {
    if pool.is_empty() || target <= 0 {
        return None;
    }

    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let n = pool.len();
    let min_change = dust_threshold + change_fee;
    let target_with_change = target + min_change;

    let mut best_mask = vec![false; n];
    let mut best_val = i64::MAX;
    let mut found = false;

    // Approximate dynamic subset-sum via randomized passes (Bitcoin Core ApproximateBestSubset)
    let mut included = vec![false; n];
    for trial in 0..48u32 {
        included.fill(false);
        let mut total_val = 0i64;

        // Pass 1: random inclusion with 50% probability, Pass 2: greedily fill remainder
        for pass in 0..2 {
            for i in 0..n {
                let pick = if pass == 0 {
                    (rng.next_u32() & 1) == 1
                } else {
                    !included[i]
                };
                if pick && !included[i] {
                    included[i] = true;
                    total_val += pool[i].effective_value;
                    if total_val >= target_with_change {
                        if total_val < best_val {
                            best_val = total_val;
                            best_mask.copy_from_slice(&included);
                            found = true;
                        }
                        included[i] = false;
                        total_val -= pool[i].effective_value;
                    }
                }
            }
        }
        if found && best_val == target_with_change && trial > 8 {
            break;
        }
    }

    if found {
        let mut selected = SmallVec::new();
        let mut eff_sum = 0i64;
        let mut total_fee = 0i64;
        let mut fee_waste = 0i64;
        for (i, &p) in best_mask.iter().enumerate() {
            if p {
                selected.push(i);
                eff_sum += pool[i].effective_value;
                total_fee += pool[i].fee;
                fee_waste += pool[i].fee - pool[i].long_term_fee;
            }
        }
        return Some(SelectionResult {
            selected,
            effective_sum: eff_sum,
            total_fee: total_fee + change_fee,
            waste: fee_waste + change_fee,
            tries: 48,
            used_bnb: false,
        });
    }

    // Single Random Draw (SRD) fallback: Fisher-Yates shuffle indices until target_with_change met
    let mut order: Vec<usize> = (0..n).collect();
    for i in (1..n).rev() {
        let j = (rng.next_u32() as usize) % (i + 1);
        order.swap(i, j);
    }

    let mut selected = SmallVec::new();
    let mut eff_sum = 0i64;
    let mut total_fee = 0i64;
    let mut fee_waste = 0i64;
    for &idx in &order {
        selected.push(idx);
        eff_sum += pool[idx].effective_value;
        total_fee += pool[idx].fee;
        fee_waste += pool[idx].fee - pool[idx].long_term_fee;
        if eff_sum >= target_with_change {
            let tries = selected.len() as u32;
            return Some(SelectionResult {
                selected,
                effective_sum: eff_sum,
                total_fee: total_fee + change_fee,
                waste: fee_waste + change_fee,
                tries,
                used_bnb: false,
            });
        }
    }

    // Last resort: check exact target without change
    if eff_sum >= target {
        return Some(SelectionResult {
            selected,
            effective_sum: eff_sum,
            total_fee,
            waste: fee_waste + (eff_sum - target),
            tries: n as u32,
            used_bnb: false,
        });
    }

    None
}
