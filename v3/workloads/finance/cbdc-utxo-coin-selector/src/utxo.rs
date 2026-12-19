use sha2::{Digest, Sha256};

#[derive(Clone, Copy)]
pub struct Utxo {
    pub txid: [u8; 32],
    pub vout: u32,
    pub value: i64,          // base units (satoshis / CBDC cents)
    pub weight_vbytes: i32,  // input vbytes (68 P2WPKH, 58 P2TR, 148 P2PKH, 105 P2SH)
    pub confirmations: u32,
    pub effective_value: i64,
    pub fee: i64,
    pub long_term_fee: i64,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct UtxoPair {
    pub value: i64,
    pub weight_vbytes: i32,
    pub pad: i32,
}

pub fn generate_wallet_utxos(
    n: usize,
    fee_rate_sat_vb: i64,
    long_term_fee_rate: i64,
) -> Vec<Utxo> {
    let mut utxos = Vec::with_capacity(n);
    let mut state: u64 = 0xD1B54A32D192ED03;

    // Realistic denomination buckets (retail CBDC vouchers + BTC dust-to-whale)
    const WEIGHTS: [i32; 4] = [58, 68, 105, 148];

    for i in 0..n {
        state = state.wrapping_add(0x9E3779B97F4A7C15);
        let mut z = state;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
        z ^= z >> 31;

        let tier = i % 10;
        let base_val: i64 = match tier {
            0..=2 => 2_500 + ((z % 9_500) as i64),
            3..=5 => 15_000 + ((z % 85_000) as i64),
            6..=7 => 120_000 + ((z % 480_000) as i64),
            8 => 750_000 + ((z % 2_250_000) as i64),
            _ => 5_000_000 + ((z % 15_000_000) as i64),
        };

        let wt = WEIGHTS[(z as usize >> 8) & 3];
        let fee = fee_rate_sat_vb * (wt as i64);
        let long_term_fee = long_term_fee_rate * (wt as i64);
        let effective_value = base_val - fee;

        let mut hasher = Sha256::new();
        hasher.update(&(i as u32).to_le_bytes());
        hasher.update(&base_val.to_le_bytes());
        hasher.update(&wt.to_le_bytes());
        let digest = hasher.finalize();
        let mut txid = [0u8; 32];
        txid.copy_from_slice(&digest);

        utxos.push(Utxo {
            txid,
            vout: (i % 4) as u32,
            value: base_val,
            weight_vbytes: wt,
            confirmations: 1 + ((z >> 16) as u32 % 500),
            effective_value,
            fee,
            long_term_fee,
        });
    }
    utxos
}
