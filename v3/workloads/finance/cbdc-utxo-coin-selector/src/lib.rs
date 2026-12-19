mod bnb;
mod srd;
mod utxo;

use sha2::{Digest, Sha256};
use utxo::{generate_wallet_utxos, Utxo, UtxoPair};
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn utxo_exn_guard(
        ptr: *const UtxoPair,
        count: i32,
        target: i64,
        fee_rate: i64,
        dust_limit: i64,
    ) -> i64;
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut hasher = Xxh64::new(0x9E3779B97F4A7C15);

    // Fee regimes in sat/vB and long-term baseline = 10 sat/vB
    let fee_regimes: [(i64, i64); 4] = [(2, 10), (8, 10), (22, 10), (48, 10)];
    let dust_limit: i64 = 546;

    let mut bnb_hits: u64 = 0;
    let mut srd_hits: u64 = 0;
    let mut exn_catches: i64 = 0;

    for (reg_idx, &(fee_rate, lt_fee_rate)) in fee_regimes.iter().enumerate() {
        let mut all_utxos = generate_wallet_utxos(180, fee_rate, lt_fee_rate);

        // Filter economical UTXOs (effective_value > 0) and sort descending by effective value
        let mut pool: Vec<Utxo> = all_utxos
            .drain(..)
            .filter(|u| u.effective_value > 0)
            .collect();
        pool.sort_by(|a, b| {
            b.effective_value
                .cmp(&a.effective_value)
                .then_with(|| a.weight_vbytes.cmp(&b.weight_vbytes))
        });

        let change_output_cost = fee_rate * 31 + lt_fee_rate * 68;
        let change_fee = fee_rate * 31;

        // 16 payment targets per fee regime (total 64 selections)
        for p in 0..16u64 {
            let target: i64 = match p % 4 {
                0 => 18_500 + (p as i64) * 3_100,
                1 => 145_000 + (p as i64) * 19_700,
                2 => 920_000 + (p as i64) * 63_000,
                _ => 4_200_000 + (p as i64) * 210_000,
            };

            let res = if let Some(b) =
                bnb::select_coins_bnb(&pool, target, change_output_cost, 12_000)
            {
                bnb_hits += 1;
                b
            } else if let Some(s) = srd::select_coins_knapsack_or_srd(
                &pool,
                target,
                change_fee,
                dust_limit,
                0xA5A5_0000 ^ ((reg_idx as u64) << 16) ^ p,
            ) {
                srd_hits += 1;
                s
            } else {
                continue;
            };

            // Verify selected UTXO set through the Wasm 3.0 tail-call + exception guard
            let pairs: Vec<UtxoPair> = res
                .selected
                .iter()
                .map(|&idx| UtxoPair {
                    value: pool[idx].value,
                    weight_vbytes: pool[idx].weight_vbytes,
                    pad: 0,
                })
                .collect();

            let guard_res = unsafe {
                utxo_exn_guard(
                    pairs.as_ptr(),
                    pairs.len() as i32,
                    target,
                    fee_rate,
                    dust_limit,
                )
            };
            if guard_res < 0 {
                exn_catches += 1;
            }

            // Compute Sha256 tx-input commitment digest
            let mut tx_hash = Sha256::new();
            for &idx in &res.selected {
                tx_hash.update(&pool[idx].txid);
                tx_hash.update(&pool[idx].vout.to_le_bytes());
            }
            let commitment = tx_hash.finalize();

            hasher.update(&res.effective_sum.to_le_bytes());
            hasher.update(&res.total_fee.to_le_bytes());
            hasher.update(&res.waste.to_le_bytes());
            hasher.update(&res.tries.to_le_bytes());
            hasher.update(&(res.used_bnb as u8).to_le_bytes());
            hasher.update(&(res.selected.len() as u32).to_le_bytes());
            hasher.update(&guard_res.to_le_bytes());
            hasher.update(&commitment[..8]);
        }

        // Explicitly exercise the Wasm 3.0 exception paths (dust output & uneconomical fee)
        let dust_probe = [UtxoPair {
            value: 10_000 + fee_rate * 68,
            weight_vbytes: 68,
            pad: 0,
        }];
        let d_rc = unsafe { utxo_exn_guard(dust_probe.as_ptr(), 1, 9_800, fee_rate, dust_limit) };
        let fee_probe = [UtxoPair {
            value: 50,
            weight_vbytes: 148,
            pad: 0,
        }];
        let f_rc = unsafe { utxo_exn_guard(fee_probe.as_ptr(), 1, 100, fee_rate, dust_limit) };
        exn_catches += (d_rc < 0) as i64 + (f_rc < 0) as i64;
        hasher.update(&d_rc.to_le_bytes());
        hasher.update(&f_rc.to_le_bytes());
    }

    hasher.update(&bnb_hits.to_le_bytes());
    hasher.update(&srd_hits.to_le_bytes());
    hasher.update(&exn_catches.to_le_bytes());
    hasher.digest()
}
