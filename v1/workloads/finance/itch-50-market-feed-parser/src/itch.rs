use byteorder::{BigEndian, ByteOrder};

/// Message-type dispatch metadata: expected payload length (including 1-byte type tag)
/// and handler ID.
#[derive(Copy, Clone)]
pub enum ItchKind {
    Unknown,
    SystemEvent,
    StockDirectory,
    StockTradingAction,
    AddOrder,
    AddOrderMpid,
    OrderExecuted,
    OrderExecutedPrice,
    OrderCancel,
    OrderDelete,
    OrderReplace,
    TradeNonCross,
    CrossTrade,
    Noii,
}

#[derive(Copy, Clone)]
pub struct DispatchEntry {
    pub kind: ItchKind,
    pub len: u16,
}

pub const fn build_dispatch_table() -> [DispatchEntry; 256] {
    let mut t = [DispatchEntry {
        kind: ItchKind::Unknown,
        len: 0,
    }; 256];
    t[b'S' as usize] = DispatchEntry { kind: ItchKind::SystemEvent, len: 12 };
    t[b'R' as usize] = DispatchEntry { kind: ItchKind::StockDirectory, len: 39 };
    t[b'H' as usize] = DispatchEntry { kind: ItchKind::StockTradingAction, len: 25 };
    t[b'A' as usize] = DispatchEntry { kind: ItchKind::AddOrder, len: 36 };
    t[b'F' as usize] = DispatchEntry { kind: ItchKind::AddOrderMpid, len: 40 };
    t[b'E' as usize] = DispatchEntry { kind: ItchKind::OrderExecuted, len: 31 };
    t[b'C' as usize] = DispatchEntry { kind: ItchKind::OrderExecutedPrice, len: 36 };
    t[b'X' as usize] = DispatchEntry { kind: ItchKind::OrderCancel, len: 23 };
    t[b'D' as usize] = DispatchEntry { kind: ItchKind::OrderDelete, len: 19 };
    t[b'U' as usize] = DispatchEntry { kind: ItchKind::OrderReplace, len: 35 };
    t[b'P' as usize] = DispatchEntry { kind: ItchKind::TradeNonCross, len: 44 };
    t[b'Q' as usize] = DispatchEntry { kind: ItchKind::CrossTrade, len: 40 };
    t[b'I' as usize] = DispatchEntry { kind: ItchKind::Noii, len: 50 };
    t
}

pub static DISPATCH_TABLE: [DispatchEntry; 256] = build_dispatch_table();

#[inline(always)]
pub fn read_ts48(buf: &[u8]) -> u64 {
    BigEndian::read_uint(buf, 6)
}

#[inline(always)]
pub fn write_ts48(buf: &mut [u8], ts_ns: u64) {
    BigEndian::write_uint(buf, ts_ns, 6);
}

pub enum DecodedMsg {
    SystemEvent {
        stock_locate: u16,
        tracking: u16,
        ts_ns: u64,
        event_code: u8,
    },
    StockDirectory {
        stock_locate: u16,
        ts_ns: u64,
        ticker: [u8; 8],
        round_lot_size: u32,
        market_category: u8,
    },
    StockTradingAction {
        stock_locate: u16,
        ts_ns: u64,
        ticker: [u8; 8],
        trading_state: u8,
    },
    AddOrder {
        stock_locate: u16,
        ts_ns: u64,
        order_ref: u64,
        side: u8,
        shares: u32,
        ticker: [u8; 8],
        price: u32,
        mpid: [u8; 4],
    },
    OrderExecuted {
        stock_locate: u16,
        ts_ns: u64,
        order_ref: u64,
        executed_shares: u32,
        match_number: u64,
        exec_price: u32,
        printable: u8,
    },
    OrderCancel {
        stock_locate: u16,
        ts_ns: u64,
        order_ref: u64,
        canceled_shares: u32,
    },
    OrderDelete {
        stock_locate: u16,
        ts_ns: u64,
        order_ref: u64,
    },
    OrderReplace {
        stock_locate: u16,
        ts_ns: u64,
        orig_order_ref: u64,
        new_order_ref: u64,
        shares: u32,
        price: u32,
    },
    TradeNonCross {
        stock_locate: u16,
        ts_ns: u64,
        order_ref: u64,
        side: u8,
        shares: u32,
        ticker: [u8; 8],
        price: u32,
        match_number: u64,
    },
    CrossTrade {
        stock_locate: u16,
        ts_ns: u64,
        shares: u64,
        ticker: [u8; 8],
        cross_price: u32,
        match_number: u64,
        cross_type: u8,
    },
    Noii {
        stock_locate: u16,
        ts_ns: u64,
        paired_shares: u64,
        imbalance_shares: u64,
        direction: u8,
        ticker: [u8; 8],
        far_price: u32,
        near_price: u32,
        current_ref_price: u32,
    },
}

#[inline]
fn copy8(src: &[u8]) -> [u8; 8] {
    [src[0], src[1], src[2], src[3], src[4], src[5], src[6], src[7]]
}

#[inline]
fn copy4(src: &[u8]) -> [u8; 4] {
    [src[0], src[1], src[2], src[3]]
}

pub fn decode_itch_message(msg: &[u8]) -> Option<DecodedMsg> {
    if msg.is_empty() {
        return None;
    }
    let tag = msg[0];
    let entry = DISPATCH_TABLE[tag as usize];
    if msg.len() < entry.len as usize {
        return None;
    }

    let stock_locate = BigEndian::read_u16(&msg[1..3]);
    let tracking = BigEndian::read_u16(&msg[3..5]);
    let ts_ns = read_ts48(&msg[5..11]);

    match entry.kind {
        ItchKind::SystemEvent => Some(DecodedMsg::SystemEvent {
            stock_locate,
            tracking,
            ts_ns,
            event_code: msg[11],
        }),
        ItchKind::StockDirectory => Some(DecodedMsg::StockDirectory {
            stock_locate,
            ts_ns,
            ticker: copy8(&msg[11..19]),
            market_category: msg[19],
            round_lot_size: BigEndian::read_u32(&msg[21..25]),
        }),
        ItchKind::StockTradingAction => Some(DecodedMsg::StockTradingAction {
            stock_locate,
            ts_ns,
            ticker: copy8(&msg[11..19]),
            trading_state: msg[19],
        }),
        ItchKind::AddOrder => Some(DecodedMsg::AddOrder {
            stock_locate,
            ts_ns,
            order_ref: BigEndian::read_u64(&msg[11..19]),
            side: msg[19],
            shares: BigEndian::read_u32(&msg[20..24]),
            ticker: copy8(&msg[24..32]),
            price: BigEndian::read_u32(&msg[32..36]),
            mpid: *b"NSDQ",
        }),
        ItchKind::AddOrderMpid => Some(DecodedMsg::AddOrder {
            stock_locate,
            ts_ns,
            order_ref: BigEndian::read_u64(&msg[11..19]),
            side: msg[19],
            shares: BigEndian::read_u32(&msg[20..24]),
            ticker: copy8(&msg[24..32]),
            price: BigEndian::read_u32(&msg[32..36]),
            mpid: copy4(&msg[36..40]),
        }),
        ItchKind::OrderExecuted => Some(DecodedMsg::OrderExecuted {
            stock_locate,
            ts_ns,
            order_ref: BigEndian::read_u64(&msg[11..19]),
            executed_shares: BigEndian::read_u32(&msg[19..23]),
            match_number: BigEndian::read_u64(&msg[23..31]),
            exec_price: 0,
            printable: b'Y',
        }),
        ItchKind::OrderExecutedPrice => Some(DecodedMsg::OrderExecuted {
            stock_locate,
            ts_ns,
            order_ref: BigEndian::read_u64(&msg[11..19]),
            executed_shares: BigEndian::read_u32(&msg[19..23]),
            match_number: BigEndian::read_u64(&msg[23..31]),
            printable: msg[31],
            exec_price: BigEndian::read_u32(&msg[32..36]),
        }),
        ItchKind::OrderCancel => Some(DecodedMsg::OrderCancel {
            stock_locate,
            ts_ns,
            order_ref: BigEndian::read_u64(&msg[11..19]),
            canceled_shares: BigEndian::read_u32(&msg[19..23]),
        }),
        ItchKind::OrderDelete => Some(DecodedMsg::OrderDelete {
            stock_locate,
            ts_ns,
            order_ref: BigEndian::read_u64(&msg[11..19]),
        }),
        ItchKind::OrderReplace => Some(DecodedMsg::OrderReplace {
            stock_locate,
            ts_ns,
            orig_order_ref: BigEndian::read_u64(&msg[11..19]),
            new_order_ref: BigEndian::read_u64(&msg[19..27]),
            shares: BigEndian::read_u32(&msg[27..31]),
            price: BigEndian::read_u32(&msg[31..35]),
        }),
        ItchKind::TradeNonCross => Some(DecodedMsg::TradeNonCross {
            stock_locate,
            ts_ns,
            order_ref: BigEndian::read_u64(&msg[11..19]),
            side: msg[19],
            shares: BigEndian::read_u32(&msg[20..24]),
            ticker: copy8(&msg[24..32]),
            price: BigEndian::read_u32(&msg[32..36]),
            match_number: BigEndian::read_u64(&msg[36..44]),
        }),
        ItchKind::CrossTrade => Some(DecodedMsg::CrossTrade {
            stock_locate,
            ts_ns,
            shares: BigEndian::read_u64(&msg[11..19]),
            ticker: copy8(&msg[19..27]),
            cross_price: BigEndian::read_u32(&msg[27..31]),
            match_number: BigEndian::read_u64(&msg[31..39]),
            cross_type: msg[39],
        }),
        ItchKind::Noii => Some(DecodedMsg::Noii {
            stock_locate,
            ts_ns,
            paired_shares: BigEndian::read_u64(&msg[11..19]),
            imbalance_shares: BigEndian::read_u64(&msg[19..27]),
            direction: msg[27],
            ticker: copy8(&msg[28..36]),
            far_price: BigEndian::read_u32(&msg[36..40]),
            near_price: BigEndian::read_u32(&msg[40..44]),
            current_ref_price: BigEndian::read_u32(&msg[44..48]),
        }),
        ItchKind::Unknown => None,
    }
}
