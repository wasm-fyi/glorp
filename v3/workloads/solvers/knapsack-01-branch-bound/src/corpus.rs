use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

#[derive(Clone, Copy, Debug)]
pub struct Item {
    pub id: u32,
    pub profit: i64,
    pub weight: i64,
}

#[derive(Clone, Debug)]
pub struct KnapsackInstance {
    pub kind: &'static str,
    pub capacity: i64,
    pub items: Vec<Item>,
}

fn next_range(rng: &mut ChaCha8Rng, lo: i64, hi_incl: i64) -> i64 {
    let span = (hi_incl - lo + 1) as u64;
    lo + (rng.next_u64() % span) as i64
}

pub fn build_knapsack_corpus() -> Vec<KnapsackInstance> {
    let mut instances = Vec::new();
    let mut rng = ChaCha8Rng::seed_from_u64(0x4B4E_4150_3031_2026);

    // 1. Exact small correlated instances (cross-checked against full 0-1 DP)
    for idx in 0..3 {
        let n = 28 + idx * 4;
        let mut items = Vec::with_capacity(n);
        let mut total_w = 0i64;
        for i in 0..n {
            let w = next_range(&mut rng, 15, 220);
            let p = w + 35 + next_range(&mut rng, -5, 5);
            total_w += w;
            items.push(Item { id: i as u32, profit: p, weight: w });
        }
        instances.push(KnapsackInstance {
            kind: "small-correlated",
            capacity: (total_w * (40 + idx as i64 * 8)) / 100,
            items,
        });
    }

    // 2. Uncorrelated medium instances (N = 96)
    {
        let n = 96;
        let mut items = Vec::with_capacity(n);
        let mut total_w = 0i64;
        for i in 0..n {
            let w = next_range(&mut rng, 10, 1000);
            let p = next_range(&mut rng, 10, 1000);
            total_w += w;
            items.push(Item { id: i as u32, profit: p, weight: w });
        }
        instances.push(KnapsackInstance {
            kind: "uncorrelated-96",
            capacity: total_w / 2,
            items,
        });
    }

    // 3. Weakly correlated medium instances (N = 110)
    {
        let n = 110;
        let mut items = Vec::with_capacity(n);
        let mut total_w = 0i64;
        for i in 0..n {
            let w = next_range(&mut rng, 50, 1000);
            let p = (w + next_range(&mut rng, -80, 80)).max(1);
            total_w += w;
            items.push(Item { id: i as u32, profit: p, weight: w });
        }
        instances.push(KnapsackInstance {
            kind: "weakly-corr-110",
            capacity: (total_w * 45) / 100,
            items,
        });
    }

    // 4. Strongly correlated instances (classic hard Martello-Toth benchmark, N = 64)
    {
        let n = 64;
        let mut items = Vec::with_capacity(n);
        let mut total_w = 0i64;
        for i in 0..n {
            let w = next_range(&mut rng, 20, 600);
            let p = w + 100;
            total_w += w;
            items.push(Item { id: i as u32, profit: p, weight: w });
        }
        instances.push(KnapsackInstance {
            kind: "strongly-corr-64",
            capacity: (total_w * 47) / 100,
            items,
        });
    }

    // 5. Almost-strongly correlated + multiple-strongly-correlated hybrid (N = 84)
    {
        let n = 84;
        let mut items = Vec::with_capacity(n);
        let mut total_w = 0i64;
        for i in 0..n {
            let w = next_range(&mut rng, 25, 500);
            let p = if w % 7 == 0 {
                w + 250 + next_range(&mut rng, -3, 3)
            } else {
                w + 90 + next_range(&mut rng, -3, 3)
            };
            total_w += w;
            items.push(Item { id: i as u32, profit: p, weight: w });
        }
        instances.push(KnapsackInstance {
            kind: "multi-strongly-corr-84",
            capacity: (total_w * 51) / 100,
            items,
        });
    }

    // 6. Inverse strongly correlated (N = 72)
    {
        let n = 72;
        let mut items = Vec::with_capacity(n);
        let mut total_w = 0i64;
        for i in 0..n {
            let p = next_range(&mut rng, 40, 600);
            let w = p + 110;
            total_w += w;
            items.push(Item { id: i as u32, profit: p, weight: w });
        }
        instances.push(KnapsackInstance {
            kind: "inverse-strongly-corr-72",
            capacity: (total_w * 49) / 100,
            items,
        });
    }

    instances
}
