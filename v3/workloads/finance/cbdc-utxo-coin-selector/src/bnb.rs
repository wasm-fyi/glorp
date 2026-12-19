use crate::utxo::Utxo;
use smallvec::SmallVec;

pub struct SelectionResult {
    pub selected: SmallVec<[usize; 32]>,
    pub effective_sum: i64,
    pub total_fee: i64,
    pub waste: i64,
    pub tries: u32,
    pub used_bnb: bool,
}

/// Bitcoin Core Branch-and-Bound (BnB) changeless UTXO coin selection.
/// Searches for a subset of `pool` (sorted descending by effective_value)
/// whose effective sum lies in [target, target + cost_of_change] while
/// minimizing the Bitcoin Core waste metric.
pub fn select_coins_bnb(
    pool: &[Utxo],
    target: i64,
    cost_of_change: i64,
    max_tries: u32,
) -> Option<SelectionResult> {
    let n = pool.len();
    if n == 0 || target <= 0 {
        return None;
    }

    // Suffix sum of positive effective values for O(1) upper-bound pruning
    let mut lookahead = vec![0i64; n + 1];
    for i in (0..n).rev() {
        lookahead[i] = lookahead[i + 1] + pool[i].effective_value.max(0);
    }
    if lookahead[0] < target {
        return None;
    }

    let mut curr_selection = vec![false; n];
    let mut best_selection = vec![false; n];
    let mut has_best = false;
    let mut best_waste = i64::MAX;

    let mut curr_value: i64 = 0;
    let mut curr_waste: i64 = 0;
    let mut curr_idx: usize = 0;
    let mut tries: u32 = 0;

    // Iterative DFS over inclusion/exclusion tree (include-first, then omit)
    loop {
        if tries >= max_tries {
            break;
        }
        tries += 1;

        let mut backtrack = false;
        if curr_value + lookahead[curr_idx] < target {
            // Cannot possibly reach target with remaining coins
            backtrack = true;
        } else if curr_value > target + cost_of_change {
            // Exceeded changeless upper window
            backtrack = true;
        } else if curr_value >= target {
            // Valid changeless match found in [target, target + cost_of_change]
            let excess = curr_value - target;
            let total_waste = curr_waste + excess;
            if !has_best || total_waste < best_waste {
                has_best = true;
                best_waste = total_waste;
                best_selection.copy_from_slice(&curr_selection);
            }
            backtrack = true;
        } else if curr_idx >= n {
            backtrack = true;
        } else {
            // Also prune if current waste already exceeds best known (when fees >= long-term fees)
            let utxo = &pool[curr_idx];
            if has_best && (utxo.fee - utxo.long_term_fee) >= 0 && curr_waste > best_waste {
                backtrack = true;
            }
        }

        if backtrack {
            // Find most recent included UTXO to exclude and continue right branch
            while curr_idx > 0 && !curr_selection[curr_idx - 1] {
                curr_idx -= 1;
            }
            if curr_idx == 0 {
                break;
            }
            curr_idx -= 1;
            curr_selection[curr_idx] = false;
            curr_value -= pool[curr_idx].effective_value;
            curr_waste -= pool[curr_idx].fee - pool[curr_idx].long_term_fee;
            curr_idx += 1;
        } else {
            // Include curr_idx
            curr_selection[curr_idx] = true;
            curr_value += pool[curr_idx].effective_value;
            curr_waste += pool[curr_idx].fee - pool[curr_idx].long_term_fee;
            curr_idx += 1;
        }
    }

    if !has_best {
        return None;
    }

    let mut selected = SmallVec::new();
    let mut eff_sum = 0i64;
    let mut total_fee = 0i64;
    for (i, &picked) in best_selection.iter().enumerate() {
        if picked {
            selected.push(i);
            eff_sum += pool[i].effective_value;
            total_fee += pool[i].fee;
        }
    }

    Some(SelectionResult {
        selected,
        effective_sum: eff_sum,
        total_fee,
        waste: best_waste,
        tries,
        used_bnb: true,
    })
}
