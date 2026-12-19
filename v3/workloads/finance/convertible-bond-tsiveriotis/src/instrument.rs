use smallvec::SmallVec;

#[derive(Clone)]
pub struct ConvertibleBond {
    pub par: f64,
    pub coupon_rate: f64,
    pub coupon_freq: usize,
    pub maturity: f64,
    pub spot: f64,
    pub conv_ratio: f64,
    pub vol: f64,
    pub risk_free: f64,
    pub credit_spread: f64,
    pub div_yield: f64,
    pub recovery: f64,
    pub call_start: f64,
    pub call_price: f64,
    pub soft_call_ratio: f64,
    pub put_start: f64,
    pub put_end: f64,
    pub put_price: f64,
    pub discrete_div_times: SmallVec<[f64; 8]>,
    pub discrete_div_amt: f64,
}

pub fn build_convertible_book() -> Vec<ConvertibleBond> {
    let mut book = Vec::with_capacity(12);
    let mut state: u64 = 0x6A09E667F3BCC909;

    for i in 0..12 {
        state = state.wrapping_add(0x9E3779B97F4A7C15);
        let mut z = state;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
        z ^= z >> 31;

        let regime = i % 3; // 0: busted credit floor, 1: balanced hybrid, 2: deep ITM equity-like
        let spot = match regime {
            0 => 48.0 + ((z % 18) as f64),
            1 => 88.0 + ((z % 24) as f64),
            _ => 132.0 + ((z % 35) as f64),
        };
        let maturity = 3.0 + ((i % 5) as f64) * 1.0;
        let mut divs = SmallVec::new();
        let mut dt_div = 0.5;
        while dt_div < maturity - 0.1 {
            divs.push(dt_div);
            dt_div += 0.5;
        }

        book.push(ConvertibleBond {
            par: 100.0,
            coupon_rate: 0.0125 + ((z >> 8) % 35) as f64 * 0.001,
            coupon_freq: 2,
            maturity,
            spot,
            conv_ratio: 1.0 + ((i % 4) as f64) * 0.05,
            vol: 0.24 + ((z >> 16) % 24) as f64 * 0.01,
            risk_free: 0.042,
            credit_spread: 0.015 + ((z >> 24) % 45) as f64 * 0.001,
            div_yield: 0.008,
            recovery: 0.40,
            call_start: maturity * 0.40,
            call_price: 102.0 + ((i % 3) as f64) * 1.5,
            soft_call_ratio: if (i & 1) == 0 { 1.30 } else { 1.00 },
            put_start: maturity * 0.50,
            put_end: maturity * 0.75,
            put_price: 98.5 + ((i % 2) as f64) * 1.5,
            discrete_div_times: divs,
            discrete_div_amt: 0.45 + ((i % 3) as f64) * 0.15,
        });
    }
    book
}
