mod ouch_parser;
mod simd_risk;

use ouch_parser::{
    decode_ouch_batch_to_soa, encode_ouch_enter, OrderBatchSoa, SymbolRef, TraderRiskLimit,
    BATCH_LEN, ERR_COLLAR_HI, ERR_MAX_NOTIONAL, ERR_NET_POS_LIMIT, ERR_SSR_UPTICK, NUM_SYMBOLS,
    NUM_TRADERS, OUCH_MSG_LEN,
};
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};
use simd_risk::{evaluate_batch_simd_risk, TraderRiskState};
use xxhash_rust::xxh3::xxh3_64;

fn build_symbol_table() -> [SymbolRef; NUM_SYMBOLS] {
    let mut syms = [SymbolRef {
        nbbo_bid: 1_000_000,
        nbbo_ask: 1_000_200,
        collar_bps: 300,
        tick_size: 100,
        ssr_active: false,
    }; NUM_SYMBOLS];

    for i in 0..NUM_SYMBOLS {
        let base_px = (250_000 + (i as i64) * 145_000) / 100 * 100; // $25 .. $475 exact pennies
        let spread = if i % 4 == 0 { 100 } else { 200 };
        syms[i] = SymbolRef {
            nbbo_bid: base_px,
            nbbo_ask: base_px + spread,
            collar_bps: (250 + ((i % 5) as i16) * 50),
            tick_size: 100,
            ssr_active: (i % 6) == 5,
        };
    }
    syms
}

fn build_trader_limits() -> [TraderRiskLimit; NUM_TRADERS] {
    let mut lims = [TraderRiskLimit {
        max_order_qty: 25_000,
        max_order_notional: 25_000_000_0000i64, // $2.5M in 1e-4 ticks
        max_net_pos: 120_000,
        max_gross_notional: 450_000_000_0000i64, // $45M
    }; NUM_TRADERS];

    for t in 0..NUM_TRADERS {
        let tier = (t % 4) as i64 + 1;
        lims[t] = TraderRiskLimit {
            max_order_qty: 10_000 * tier,
            max_order_notional: 1_500_000_0000i64 * tier,
            max_net_pos: 60_000 * tier,
            max_gross_notional: 350_000_000_0000i64 * tier,
        };
    }
    lims
}

fn verify_kat(symbols: &[SymbolRef; NUM_SYMBOLS], limits: &[TraderRiskLimit; NUM_TRADERS]) -> bool {
    let mut wire = vec![0u8; BATCH_LEN * OUCH_MSG_LEN];
    let mut soa = Box::new(OrderBatchSoa::default());
    let mut state = TraderRiskState::default();

    // Fill batch with valid baseline orders first
    for i in 0..BATCH_LEN {
        let sym = &symbols[0];
        encode_ouch_enter(
            &mut wire[i * OUCH_MSG_LEN..(i + 1) * OUCH_MSG_LEN],
            (i as u64) + 1,
            b'B',
            100,
            0,
            sym.nbbo_ask as u32,
            1, // trader 1
            0,
        );
    }

    // Order 0: clean valid order
    // Order 1: fat-finger price (+25% above collar) -> ERR_COLLAR_HI
    let s0 = &symbols[0];
    encode_ouch_enter(
        &mut wire[1 * OUCH_MSG_LEN..2 * OUCH_MSG_LEN],
        10001,
        b'B',
        100,
        0,
        ((s0.nbbo_ask * 125) / 100 / 100 * 100) as u32,
        1,
        0,
    );

    // Order 2: excessive notional (qty within max_qty=20000? Let's use sym 15 price ~$242 * 18000 = $4.36M > trader0 $1.5M)
    let s15 = &symbols[15];
    encode_ouch_enter(
        &mut wire[2 * OUCH_MSG_LEN..3 * OUCH_MSG_LEN],
        10002,
        b'B',
        9_500,
        15,
        s15.nbbo_ask as u32,
        0, // trader 0 max_notional = $1.5M
        0,
    );

    // Order 3: Short sale ('T') on SSR symbol 5 at NBBO bid -> ERR_SSR_UPTICK
    let s5 = &symbols[5];
    encode_ouch_enter(
        &mut wire[3 * OUCH_MSG_LEN..4 * OUCH_MSG_LEN],
        10003,
        b'T',
        200,
        5,
        s5.nbbo_bid as u32,
        1,
        0,
    );

    // Orders 4..8: Trader 0 buys 10,000 shares of sym 0 five times -> 50,000 <= 60,000 OK;
    // Order 9: Trader 0 buys 15,000 more -> 65,000 > 60,000 -> ERR_NET_POS_LIMIT!
    for k in 4..9 {
        encode_ouch_enter(
            &mut wire[k * OUCH_MSG_LEN..(k + 1) * OUCH_MSG_LEN],
            10010 + k as u64,
            b'B',
            9_000,
            0,
            s0.nbbo_ask as u32,
            0,
            0,
        );
    }
    // 5 * 9000 = 45,000; now +18,000 would be 63,000 > 60,000 -> rejected (note max_qty for trd0=10000, so use 2 orders of 9000)
    encode_ouch_enter(
        &mut wire[9 * OUCH_MSG_LEN..10 * OUCH_MSG_LEN],
        10020,
        b'B',
        9_000,
        0,
        s0.nbbo_ask as u32,
        0,
        0,
    );
    encode_ouch_enter(
        &mut wire[10 * OUCH_MSG_LEN..11 * OUCH_MSG_LEN],
        10021,
        b'B',
        9_000,
        0,
        s0.nbbo_ask as u32,
        0,
        0,
    );

    decode_ouch_batch_to_soa(&wire, symbols, limits, &mut soa);
    evaluate_batch_simd_risk(&mut soa, limits, &mut state);

    if soa.reject_flags[0] != 0 {
        return false;
    }
    if (soa.reject_flags[1] & ERR_COLLAR_HI) == 0 {
        return false;
    }
    if (soa.reject_flags[2] & ERR_MAX_NOTIONAL) == 0 {
        return false;
    }
    if (soa.reject_flags[3] & ERR_SSR_UPTICK) == 0 {
        return false;
    }
    // Orders 4..9 sum to 54,000 <= 60,000 (accepted), Order 10 reaches 63,000 > 60,000 (rejected)
    if soa.reject_flags[9] != 0 || (soa.reject_flags[10] & ERR_NET_POS_LIMIT) == 0 {
        return false;
    }
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let symbols = build_symbol_table();
    let limits = build_trader_limits();

    if !verify_kat(&symbols, &limits) {
        return 0xDEAD0001;
    }

    let mut rng = ChaCha8Rng::seed_from_u64(0x5049_4C4C_4152_4F55);
    let mut wire = vec![0u8; BATCH_LEN * OUCH_MSG_LEN];
    let mut soa = Box::new(OrderBatchSoa::default());
    let mut state = TraderRiskState::default();

    // Process 48 batches x 1,024 Pillar/OUCH orders = 49,152 pre-trade risk checks
    for batch in 0..48usize {
        for i in 0..BATCH_LEN {
            let r0 = rng.next_u64();
            let r1 = rng.next_u64();

            let sym_idx = (r0 as usize) % NUM_SYMBOLS;
            let trd_idx = ((r0 >> 8) as usize) % NUM_TRADERS;
            let sym = &symbols[sym_idx];

            let side_roll = (r0 >> 16) % 10;
            let side = if side_roll < 4 {
                b'B'
            } else if side_roll < 8 {
                b'S'
            } else if side_roll == 8 {
                b'T'
            } else {
                b'E'
            };

            let mut shares = 100 + (((r0 >> 24) % 90) as u32) * 100;
            let mid = (sym.nbbo_bid + sym.nbbo_ask) / 2;
            let mut offset_ticks = (((r1 & 0xFF) as i64) - 128) * 100;

            // Inject ~4% fat-finger / oversized / sub-penny anomalies
            let anomaly = (r1 >> 16) % 100;
            if anomaly == 0 {
                offset_ticks = (mid / 8) / 100 * 100; // collar breach
            } else if anomaly == 1 {
                shares = 45_000; // max qty / notional breach
            } else if anomaly == 2 {
                offset_ticks += 37; // sub-penny tick violation
            }

            let price = (mid + offset_ticks).max(100) as u32;
            let collar_adj = (((r1 >> 24) % 11) as i16) - 5;
            let token = ((batch as u64) << 16) | (i as u64);

            encode_ouch_enter(
                &mut wire[i * OUCH_MSG_LEN..(i + 1) * OUCH_MSG_LEN],
                token,
                side,
                shares,
                sym_idx as u16,
                price,
                trd_idx as u16,
                collar_adj,
            );
        }

        decode_ouch_batch_to_soa(&wire, &symbols, &limits, &mut soa);
        evaluate_batch_simd_risk(&mut soa, &limits, &mut state);
    }

    let mut summary = Vec::with_capacity(256);
    summary.extend_from_slice(&state.accepted_count.to_le_bytes());
    summary.extend_from_slice(&state.rejected_count.to_le_bytes());
    summary.extend_from_slice(&(state.accepted_notional as i64).to_le_bytes());
    for c in state.reason_counts {
        summary.extend_from_slice(&c.to_le_bytes());
    }
    for t in 0..NUM_TRADERS {
        summary.extend_from_slice(&state.gross_notional[t].to_le_bytes());
        for s in 0..NUM_SYMBOLS {
            if (s & 3) == 0 {
                summary.extend_from_slice(&state.net_pos[t][s].to_le_bytes());
            }
        }
    }
    xxh3_64(&summary)
}
