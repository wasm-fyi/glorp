use alloc::vec::Vec;
use xxhash_rust::xxh3::xxh3_64;
use crate::wqs::{
    solve_kmedian_exact_2d, solve_kmedian_wqs, solve_quad_partition_exact_2d,
    solve_quad_partition_wqs, solve_stock_k_wqs, WqsResult,
};

fn splitmix(state: &mut u64) -> u64 {
    let mut z = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
    *state = z;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

fn push_result(buf: &mut Vec<u8>, res: WqsResult) {
    buf.extend_from_slice(&res.opt_cost.to_le_bytes());
    buf.extend_from_slice(&res.opt_lambda.to_le_bytes());
    buf.extend_from_slice(&(res.min_cnt_at_opt as u64).to_le_bytes());
    buf.extend_from_slice(&(res.max_cnt_at_opt as u64).to_le_bytes());
    buf.extend_from_slice(&(res.iterations as u64).to_le_bytes());
}

pub fn run_wqs_suite() -> u64 {
    let mut rng: u64 = 0xA11E_9000_571C_0001;
    let mut digest_bytes: Vec<u8> = Vec::with_capacity(2048);

    // 1. Exact cross-validation of Quadratic Partition WQS vs O(n^2 k) 2D DP
    for &(n, k) in &[(40usize, 7usize), (64, 15), (90, 22), (80, 1)] {
        let mut weights = Vec::with_capacity(n);
        for _ in 0..n {
            weights.push(1 + (splitmix(&mut rng) % 250) as i64);
        }
        let wqs = solve_quad_partition_wqs(&weights, k);
        let exact = solve_quad_partition_exact_2d(&weights, k);
        assert_eq!(wqs.opt_cost, exact);
        push_result(&mut digest_bytes, wqs);
    }

    // 2. Large-scale Quadratic Partition WQS (n = 4000, k = 120 and k = 450)
    for &(n, k) in &[(2000usize, 80usize), (4000, 250)] {
        let mut weights = Vec::with_capacity(n);
        for _ in 0..n {
            weights.push(1 + (splitmix(&mut rng) % 100) as i64);
        }
        let wqs = solve_quad_partition_wqs(&weights, k);
        push_result(&mut digest_bytes, wqs);
    }

    // 3. Exact cross-validation of 1D k-Median WQS vs O(n^2 k) 2D DP
    for &(n, k) in &[(36usize, 6usize), (60, 12), (75, 19)] {
        let mut coords = Vec::with_capacity(n);
        let mut cur = 10i64;
        for _ in 0..n {
            cur += 1 + (splitmix(&mut rng) % 40) as i64;
            coords.push(cur);
        }
        let wqs = solve_kmedian_wqs(&coords, k);
        let exact = solve_kmedian_exact_2d(&coords, k);
        assert_eq!(wqs.opt_cost, exact);
        push_result(&mut digest_bytes, wqs);
    }

    // 4. Large-scale 1D k-Median WQS (n = 2500, k = 95)
    {
        let n = 2500usize;
        let mut coords = Vec::with_capacity(n);
        let mut cur = 0i64;
        for _ in 0..n {
            cur += 1 + (splitmix(&mut rng) % 50) as i64;
            coords.push(cur);
        }
        let wqs = solve_kmedian_wqs(&coords, 95);
        push_result(&mut digest_bytes, wqs);
    }

    // 5. Stock k-transaction WQS including collinear equal-gain plateau tie-breaking
    {
        // Repeated equal-amplitude sawtooth creates a wide collinear plateau at fee = 20
        let mut plateau_prices = Vec::with_capacity(120);
        for i in 0..120 {
            plateau_prices.push(if (i & 1) == 0 { 100 } else { 120 });
        }
        let wqs_plateau = solve_stock_k_wqs(&plateau_prices, 25);
        assert_eq!(wqs_plateau.opt_cost, 500);
        push_result(&mut digest_bytes, wqs_plateau);

        // Random volatile price series (n = 5000, k = 300)
        let mut prices = Vec::with_capacity(5000);
        let mut p = 1000i64;
        for _ in 0..5000 {
            let delta = ((splitmix(&mut rng) % 101) as i64) - 50;
            p = (p + delta).max(20);
            prices.push(p);
        }
        let wqs_large = solve_stock_k_wqs(&prices, 300);
        push_result(&mut digest_bytes, wqs_large);
    }

    xxh3_64(&digest_bytes)
}
