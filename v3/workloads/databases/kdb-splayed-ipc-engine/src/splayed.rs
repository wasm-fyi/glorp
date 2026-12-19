// Splayed Columnar Tick Tables ('p# parted symbol index, sorted timestamps)

use xxhash_rust::xxh3::xxh3_64;

pub const NUM_SYMS: usize = 64;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Attr {
    None,
    Sorted, // 's#
    Parted, // 'p#
}

pub struct SymPool {
    pub names: Vec<String>,
}

impl SymPool {
    pub fn new(n: usize) -> Self {
        let prefixes = ["AAPL", "MSFT", "NVDA", "GOOG", "AMZN", "META", "TSLA", "JPM"];
        let mut names = Vec::with_capacity(n);
        for i in 0..n {
            let p = prefixes[i % prefixes.len()];
            names.push(format!("{p}{:02}", i / prefixes.len()));
        }
        Self { names }
    }
}

pub struct PartitionIndex {
    pub starts: Vec<u32>,
    pub ends: Vec<u32>,
}

impl PartitionIndex {
    pub fn build_parted(syms: &[u32], num_syms: usize) -> Self {
        let mut starts = vec![u32::MAX; num_syms];
        let mut ends = vec![0u32; num_syms];
        for (i, &s) in syms.iter().enumerate() {
            let idx = s as usize;
            if starts[idx] == u32::MAX {
                starts[idx] = i as u32;
            }
            ends[idx] = (i + 1) as u32;
        }
        Self { starts, ends }
    }
}

pub struct TradeTable {
    pub time: Vec<i64>,
    pub sym: Vec<u32>,
    pub price: Vec<f32>,
    pub size: Vec<i32>,
    pub side: Vec<u8>,
    pub parted_sym: PartitionIndex,
    pub sym_attr: Attr,
    pub time_attr: Attr,
}

pub struct QuoteTable {
    pub time: Vec<i64>,
    pub sym: Vec<u32>,
    pub bid: Vec<f32>,
    pub ask: Vec<f32>,
    pub bsize: Vec<i32>,
    pub asize: Vec<i32>,
    pub parted_sym: PartitionIndex,
    pub sym_attr: Attr,
    pub time_attr: Attr,
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

pub fn generate_splayed_tick_db(trades_per_sym: usize, quotes_per_sym: usize) -> (TradeTable, QuoteTable) {
    let mut rng = 0x2026_1218_F1E2_D3C4u64;
    let total_t = NUM_SYMS * trades_per_sym;
    let total_q = NUM_SYMS * quotes_per_sym;

    let mut t_time = Vec::with_capacity(total_t);
    let mut t_sym = Vec::with_capacity(total_t);
    let mut t_price = Vec::with_capacity(total_t);
    let mut t_size = Vec::with_capacity(total_t);
    let mut t_side = Vec::with_capacity(total_t);

    let mut q_time = Vec::with_capacity(total_q);
    let mut q_sym = Vec::with_capacity(total_q);
    let mut q_bid = Vec::with_capacity(total_q);
    let mut q_ask = Vec::with_capacity(total_q);
    let mut q_bsize = Vec::with_capacity(total_q);
    let mut q_asize = Vec::with_capacity(total_q);

    // Market open 09:30:00.000_000_000 in nanoseconds
    let base_ns: i64 = 34_200_000_000_000;

    for s in 0..NUM_SYMS {
        let mut px = 80.0f32 + (s as f32) * 3.5;
        let mut qt = base_ns;
        for _ in 0..quotes_per_sym {
            let r = splitmix64(&mut rng);
            qt += 120_000 + ((r & 0x3FFFF) as i64);
            let tick = ((r >> 20) % 5) as i32 - 2;
            px = (px + (tick as f32) * 0.01).max(10.0);
            let spread = 0.01 + (((r >> 28) & 7) as f32) * 0.01;
            q_time.push(qt);
            q_sym.push(s as u32);
            q_bid.push(px);
            q_ask.push(px + spread);
            q_bsize.push(100 + (((r >> 36) % 20) as i32) * 100);
            q_asize.push(100 + (((r >> 44) % 20) as i32) * 100);
        }

        let mut tt = base_ns + 400_000;
        let mut tpx = 80.0f32 + (s as f32) * 3.5;
        for _ in 0..trades_per_sym {
            let r = splitmix64(&mut rng);
            tt += 500_000 + ((r & 0xFFFFF) as i64);
            let tick = ((r >> 20) % 5) as i32 - 2;
            tpx = (tpx + (tick as f32) * 0.01).max(10.0);
            t_time.push(tt);
            t_sym.push(s as u32);
            t_price.push(tpx);
            t_size.push(50 + (((r >> 32) % 30) as i32) * 25);
            t_side.push(((r >> 48) & 1) as u8);
        }
    }

    let t_parted = PartitionIndex::build_parted(&t_sym, NUM_SYMS);
    let q_parted = PartitionIndex::build_parted(&q_sym, NUM_SYMS);

    let trades = TradeTable {
        time: t_time,
        sym: t_sym,
        price: t_price,
        size: t_size,
        side: t_side,
        parted_sym: t_parted,
        sym_attr: Attr::Parted,
        time_attr: Attr::Sorted,
    };

    let quotes = QuoteTable {
        time: q_time,
        sym: q_sym,
        bid: q_bid,
        ask: q_ask,
        bsize: q_bsize,
        asize: q_asize,
        parted_sym: q_parted,
        sym_attr: Attr::Parted,
        time_attr: Attr::Sorted,
    };

    (trades, quotes)
}

pub fn table_digest(trades: &TradeTable, quotes: &QuoteTable) -> u64 {
    let tb = bytemuck::cast_slice::<i64, u8>(&trades.time);
    let qb = bytemuck::cast_slice::<i64, u8>(&quotes.time);
    xxh3_64(tb) ^ xxh3_64(qb).rotate_left(19)
}
