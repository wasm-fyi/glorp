pub const BATCH_LEN: usize = 1024;
pub const OUCH_MSG_LEN: usize = 48;
pub const NUM_SYMBOLS: usize = 32;
pub const NUM_TRADERS: usize = 16;

// Risk rejection bitmask flags
pub const ERR_BAD_MSG: u32 = 1 << 0;
pub const ERR_BAD_QTY: u32 = 1 << 1;
pub const ERR_COLLAR_LO: u32 = 1 << 2;
pub const ERR_COLLAR_HI: u32 = 1 << 3;
pub const ERR_MAX_NOTIONAL: u32 = 1 << 4;
pub const ERR_TICK_ALIGN: u32 = 1 << 5;
pub const ERR_SSR_UPTICK: u32 = 1 << 6;
pub const ERR_NET_POS_LIMIT: u32 = 1 << 7;
pub const ERR_GROSS_CREDIT: u32 = 1 << 8;

#[repr(C, align(16))]
pub struct OrderBatchSoa {
    pub prices: [i64; BATCH_LEN],        // Fixed-point 1e-4 USD
    pub qtys: [i64; BATCH_LEN],          // Positive share quantity
    pub signed_qtys: [i64; BATCH_LEN],   // +qty (Buy) or -qty (Sell/Short)
    pub collar_lo: [i64; BATCH_LEN],     // Lower price collar (1e-4 USD)
    pub collar_hi: [i64; BATCH_LEN],     // Upper price collar (1e-4 USD)
    pub max_notional: [i64; BATCH_LEN],  // Max notional in 1e-4 USD * shares
    pub max_qty: [i64; BATCH_LEN],       // Max single-order shares
    pub ref_bid: [i64; BATCH_LEN],       // NBBO bid (1e-4 USD)
    pub ssr_short: [i64; BATCH_LEN],     // 1 if short-sale + SSR active, else 0
    pub tick_size: [i64; BATCH_LEN],     // Minimum price increment (e.g. 100 = $0.01)
    pub symbol_idx: [u16; BATCH_LEN],
    pub trader_idx: [u16; BATCH_LEN],
    pub reject_flags: [u32; BATCH_LEN],
    pub token_hashes: [u64; BATCH_LEN],
}

impl Default for OrderBatchSoa {
    fn default() -> Self {
        Self {
            prices: [0; BATCH_LEN],
            qtys: [0; BATCH_LEN],
            signed_qtys: [0; BATCH_LEN],
            collar_lo: [0; BATCH_LEN],
            collar_hi: [0; BATCH_LEN],
            max_notional: [0; BATCH_LEN],
            max_qty: [0; BATCH_LEN],
            ref_bid: [0; BATCH_LEN],
            ssr_short: [0; BATCH_LEN],
            tick_size: [100; BATCH_LEN],
            symbol_idx: [0; BATCH_LEN],
            trader_idx: [0; BATCH_LEN],
            reject_flags: [0; BATCH_LEN],
            token_hashes: [0; BATCH_LEN],
        }
    }
}

#[derive(Clone, Copy)]
pub struct SymbolRef {
    pub nbbo_bid: i64,      // 1e-4 USD (e.g. 1_500_000 = $150.00)
    pub nbbo_ask: i64,
    pub collar_bps: i16,    // signed/unsigned collar bps (e.g. 500 = 5%)
    pub tick_size: i64,     // 100 = $0.01
    pub ssr_active: bool,   // Rule 201 Short Sale Restriction
}

#[derive(Clone, Copy)]
pub struct TraderRiskLimit {
    pub max_order_qty: i64,
    pub max_order_notional: i64, // 1e-4 USD * shares
    pub max_net_pos: i64,        // per-symbol max abs shares
    pub max_gross_notional: i64, // total desk gross notional (1e-4 USD * shares)
}

pub fn encode_ouch_enter(
    buf: &mut [u8],
    token_id: u64,
    side: u8,
    shares: u32,
    sym_idx: u16,
    price: u32,
    trader_idx: u16,
    collar_delta_ticks: i16,
) {
    // 48-byte Pillar/OUCH-style Enter Order message
    buf[0] = b'O';
    buf[1..9].copy_from_slice(&token_id.to_be_bytes());
    buf[9] = side; // 'B' buy, 'S' sell, 'T' short, 'E' short exempt
    buf[10..14].copy_from_slice(&shares.to_be_bytes());
    buf[14..16].copy_from_slice(&sym_idx.to_be_bytes());
    buf[16..20].copy_from_slice(&price.to_be_bytes());
    buf[20..22].copy_from_slice(&trader_idx.to_be_bytes());
    buf[22..24].copy_from_slice(&collar_delta_ticks.to_be_bytes());
    // Remaining 24 bytes: TIF, capacity, ISO/cross flags, deterministic payload
    let tif: u32 = 99999; // DAY
    buf[24..28].copy_from_slice(&tif.to_be_bytes());
    buf[28] = b'A'; // Agency
    buf[29] = b'Y'; // Display
    let crc = crc32fast::hash(&buf[0..30]);
    buf[30..34].copy_from_slice(&crc.to_be_bytes());
    for i in 34..OUCH_MSG_LEN {
        buf[i] = ((token_id >> ((i - 34) * 3)) & 0xFF) as u8;
    }
}

pub fn decode_ouch_batch_to_soa(
    wire: &[u8],
    symbols: &[SymbolRef; NUM_SYMBOLS],
    limits: &[TraderRiskLimit; NUM_TRADERS],
    soa: &mut OrderBatchSoa,
) {
    for i in 0..BATCH_LEN {
        let msg = &wire[i * OUCH_MSG_LEN..(i + 1) * OUCH_MSG_LEN];
        let mut flags = 0u32;
        if msg[0] != b'O' {
            flags |= ERR_BAD_MSG;
        }

        let token = u64::from_be_bytes(msg[1..9].try_into().unwrap());
        let side = msg[9];
        let shares = u32::from_be_bytes(msg[10..14].try_into().unwrap()) as i64;
        let sym_raw = u16::from_be_bytes(msg[14..16].try_into().unwrap()) as usize;
        let price = u32::from_be_bytes(msg[16..20].try_into().unwrap()) as i64;
        let trd_raw = u16::from_be_bytes(msg[20..22].try_into().unwrap()) as usize;
        // Sign-extended i16 -> i64 tick adjustment (exercises wasm sign-ext)
        let delta_ticks = i16::from_be_bytes(msg[22..24].try_into().unwrap()) as i64;

        let sym_idx = sym_raw % NUM_SYMBOLS;
        let trd_idx = trd_raw % NUM_TRADERS;
        let sref = &symbols[sym_idx];
        let tlim = &limits[trd_idx];

        let side_sign: i64 = match side {
            b'B' => 1,
            b'S' | b'T' | b'E' => -1,
            _ => {
                flags |= ERR_BAD_MSG;
                0
            }
        };

        let mid = (sref.nbbo_bid + sref.nbbo_ask) / 2;
        let band = (mid * (sref.collar_bps as i64)) / 10_000 + delta_ticks.abs() * sref.tick_size;

        soa.prices[i] = price;
        soa.qtys[i] = shares;
        soa.signed_qtys[i] = shares * side_sign;
        soa.collar_lo[i] = (mid - band).max(sref.tick_size);
        soa.collar_hi[i] = mid + band;
        soa.max_notional[i] = tlim.max_order_notional;
        soa.max_qty[i] = tlim.max_order_qty;
        soa.ref_bid[i] = sref.nbbo_bid;
        soa.ssr_short[i] = if side == b'T' && sref.ssr_active { 1 } else { 0 };
        soa.tick_size[i] = sref.tick_size;
        soa.symbol_idx[i] = sym_idx as u16;
        soa.trader_idx[i] = trd_idx as u16;
        soa.reject_flags[i] = flags;
        soa.token_hashes[i] = token;
    }
}
