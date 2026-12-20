#![no_std]

mod corpus;
mod itch;
mod order_map;

use byteorder::{BigEndian, ByteOrder};
use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use corpus::{generate_itch_stream, FEED_BUF_SIZE};
use itch::{decode_itch_message, DecodedMsg};
use order_map::{OrderStatsMap, MAX_SYMBOLS};
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

struct Workspace {
    feed: [u8; FEED_BUF_SIZE],
    map: OrderStatsMap,
}

static WORKSPACE: StateCell<Workspace> = StateCell(UnsafeCell::new(Workspace {
    feed: [0; FEED_BUF_SIZE],
    map: OrderStatsMap::new(),
}));

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *WORKSPACE.0.get() };
    ws.map.reset();

    let stream_len = generate_itch_stream(&mut ws.feed);
    let mut hasher = Xxh64::new(0x49544348_35303030);

    let mut pos: usize = 0;
    let mut prev_ts_ns: u64 = 0;
    let mut msg_count: u64 = 0;
    let mut monotonic_ok: u64 = 1;
    let mut sys_event_mask: u64 = 0;
    let mut noii_imbalance_sum: u64 = 0;

    while pos + 2 <= stream_len {
        let msg_len = BigEndian::read_u16(&ws.feed[pos..pos + 2]) as usize;
        pos += 2;
        if msg_len == 0 || pos + msg_len > stream_len {
            break;
        }
        let slice = &ws.feed[pos..pos + msg_len];
        pos += msg_len;

        if let Some(decoded) = decode_itch_message(slice) {
            msg_count += 1;
            match decoded {
                DecodedMsg::SystemEvent {
                    stock_locate,
                    tracking,
                    ts_ns,
                    event_code,
                } => {
                    if ts_ns < prev_ts_ns {
                        monotonic_ok = 0;
                    }
                    prev_ts_ns = ts_ns;
                    sys_event_mask = (sys_event_mask << 8) | (event_code as u64);
                    hasher.update(&ts_ns.to_le_bytes());
                    hasher.update(&[event_code, stock_locate as u8, tracking as u8]);
                }
                DecodedMsg::StockDirectory {
                    stock_locate,
                    ts_ns,
                    ticker,
                    round_lot_size,
                    market_category,
                } => {
                    prev_ts_ns = ts_ns;
                    let idx = (stock_locate as usize) % MAX_SYMBOLS;
                    ws.map.symbols[idx].ticker = ticker;
                    hasher.update(&ticker);
                    hasher.update(&round_lot_size.to_le_bytes());
                    hasher.update(&[market_category]);
                }
                DecodedMsg::StockTradingAction {
                    stock_locate,
                    ts_ns,
                    ticker: _,
                    trading_state,
                } => {
                    prev_ts_ns = ts_ns;
                    let idx = (stock_locate as usize) % MAX_SYMBOLS;
                    ws.map.symbols[idx].trading_state = trading_state;
                    hasher.update(&[trading_state]);
                }
                DecodedMsg::AddOrder {
                    stock_locate,
                    ts_ns,
                    order_ref,
                    side,
                    shares,
                    ticker: _,
                    price,
                    mpid,
                } => {
                    if ts_ns < prev_ts_ns {
                        monotonic_ok = 0;
                    }
                    prev_ts_ns = ts_ns;
                    ws.map
                        .insert_order(order_ref, stock_locate, side, shares, price, ts_ns);
                    hasher.update(&mpid);
                    hasher.update(&price.to_le_bytes());
                }
                DecodedMsg::OrderExecuted {
                    stock_locate: _,
                    ts_ns,
                    order_ref,
                    executed_shares,
                    match_number,
                    exec_price,
                    printable,
                } => {
                    if ts_ns < prev_ts_ns {
                        monotonic_ok = 0;
                    }
                    prev_ts_ns = ts_ns;
                    let fill_px = ws.map.execute_order(order_ref, executed_shares, exec_price, ts_ns);
                    hasher.update(&match_number.to_le_bytes());
                    hasher.update(&fill_px.to_le_bytes());
                    hasher.update(&[printable]);
                }
                DecodedMsg::OrderCancel {
                    stock_locate: _,
                    ts_ns,
                    order_ref,
                    canceled_shares,
                } => {
                    prev_ts_ns = ts_ns;
                    ws.map.cancel_order(order_ref, canceled_shares, ts_ns);
                }
                DecodedMsg::OrderDelete {
                    stock_locate: _,
                    ts_ns,
                    order_ref,
                } => {
                    prev_ts_ns = ts_ns;
                    ws.map.delete_order(order_ref, ts_ns);
                }
                DecodedMsg::OrderReplace {
                    stock_locate: _,
                    ts_ns,
                    orig_order_ref,
                    new_order_ref,
                    shares,
                    price,
                } => {
                    prev_ts_ns = ts_ns;
                    ws.map
                        .replace_order(orig_order_ref, new_order_ref, shares, price, ts_ns);
                }
                DecodedMsg::TradeNonCross {
                    stock_locate,
                    ts_ns,
                    order_ref: _,
                    side: _,
                    shares,
                    ticker: _,
                    price,
                    match_number,
                } => {
                    prev_ts_ns = ts_ns;
                    let idx = (stock_locate as usize) % MAX_SYMBOLS;
                    let sym = &mut ws.map.symbols[idx];
                    sym.trade_count += 1;
                    sym.exec_volume += shares as u64;
                    sym.notional_4dec = sym
                        .notional_4dec
                        .wrapping_add((shares as u64).wrapping_mul(price as u64));
                    sym.last_price = price;
                    sym.last_ts_ns = ts_ns;
                    hasher.update(&match_number.to_le_bytes());
                }
                DecodedMsg::CrossTrade {
                    stock_locate,
                    ts_ns,
                    shares,
                    ticker: _,
                    cross_price,
                    match_number,
                    cross_type,
                } => {
                    prev_ts_ns = ts_ns;
                    let idx = (stock_locate as usize) % MAX_SYMBOLS;
                    let sym = &mut ws.map.symbols[idx];
                    sym.trade_count += 1;
                    sym.exec_volume += shares;
                    sym.notional_4dec = sym
                        .notional_4dec
                        .wrapping_add(shares.wrapping_mul(cross_price as u64));
                    sym.last_price = cross_price;
                    sym.last_ts_ns = ts_ns;
                    hasher.update(&match_number.to_le_bytes());
                    hasher.update(&[cross_type]);
                }
                DecodedMsg::Noii {
                    stock_locate: _,
                    ts_ns,
                    paired_shares,
                    imbalance_shares,
                    direction,
                    ticker: _,
                    far_price,
                    near_price,
                    current_ref_price,
                } => {
                    prev_ts_ns = ts_ns;
                    noii_imbalance_sum = noii_imbalance_sum
                        .wrapping_add(paired_shares)
                        .wrapping_add(imbalance_shares);
                    hasher.update(&far_price.to_le_bytes());
                    hasher.update(&near_price.to_le_bytes());
                    hasher.update(&current_ref_price.to_le_bytes());
                    hasher.update(&[direction]);
                }
            }
        }
    }

    hasher.update(&msg_count.to_le_bytes());
    hasher.update(&monotonic_ok.to_le_bytes());
    hasher.update(&sys_event_mask.to_le_bytes());
    hasher.update(&noii_imbalance_sum.to_le_bytes());
    hasher.update(&ws.map.active_orders.to_le_bytes());

    let mut s = 0;
    while s < MAX_SYMBOLS {
        let sym = &ws.map.symbols[s];
        hasher.update(&sym.ticker);
        hasher.update(&sym.add_count.to_le_bytes());
        hasher.update(&sym.exec_count.to_le_bytes());
        hasher.update(&sym.cancel_count.to_le_bytes());
        hasher.update(&sym.replace_count.to_le_bytes());
        hasher.update(&sym.trade_count.to_le_bytes());
        hasher.update(&sym.buy_resting.to_le_bytes());
        hasher.update(&sym.sell_resting.to_le_bytes());
        hasher.update(&sym.exec_volume.to_le_bytes());
        hasher.update(&sym.notional_4dec.to_le_bytes());
        hasher.update(&sym.last_price.to_le_bytes());
        hasher.update(&sym.last_ts_ns.to_le_bytes());
        s += 1;
    }

    hasher.digest()
}
