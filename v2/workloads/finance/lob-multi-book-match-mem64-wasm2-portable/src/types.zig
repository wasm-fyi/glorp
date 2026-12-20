/// Core exchange domain types for the Memory64 Multi-Symbol L3 LOB Matching Engine.
pub const NUM_SYMBOLS: usize = 16;
pub const MAX_ORDERS: usize = 1_114_112; // > 1,048,576 simultaneous active resting orders
pub const HASH_CAP: usize = 2_097_152;   // 2^21 open-addressed order-ID index table
pub const MAX_LEVELS: usize = 32_768;    // Active price levels across all 16 symbols x 2 sides
pub const MAX_BTREE_NODES: usize = 8_192;
pub const MAX_STOP_ORDERS: usize = 16_384;
pub const MAX_PEG_ORDERS: usize = 16_384;

pub const NULL_IDX: u32 = 0xFFFF_FFFF;

pub const Side = enum(u8) {
    bid = 0,
    ask = 1,
};

pub const OrderKind = enum(u8) {
    limit = 0,
    market = 1,
    iceberg = 2,
    peg_mid = 3,
    peg_primary = 4,
    stop_limit = 5,
    stop_market = 6,
};

pub const TimeInForce = enum(u8) {
    gtc = 0,
    ioc = 1,
    fok = 2,
};

pub const StpMode = enum(u8) {
    none = 0,
    cancel_newest = 1,
    cancel_oldest = 2,
    decrement_and_cancel = 3,
    cancel_both = 4,
};

/// Compact 48-byte resting order record stored in Memory64 arena.
pub const Order = extern struct {
    order_id: u64,
    price: i64,         // Price in signed integer ticks (e.g. $0.01 = 1 tick)
    prev_idx: u32,      // Intrusive FIFO doubly-linked list previous slot
    next_idx: u32,      // Intrusive FIFO doubly-linked list next slot
    display_qty: u32,   // Currently visible quantity at price level
    hidden_qty: u32,    // Iceberg reserve quantity (replenished on display exhaustion)
    peak_qty: u32,      // Iceberg display slice size
    limit_cap_off: i32, // Signed cap offset for pegged orders or stop limit offset
    firm_id: u16,       // Clearing firm ID for Self-Trade Prevention (STP)
    symbol_id: u8,
    side: u8,           // @intFromEnum(Side)
    kind: u8,           // @intFromEnum(OrderKind)
    tif: u8,            // @intFromEnum(TimeInForce)
    stp_mode: u8,       // @intFromEnum(StpMode)
    active: u8,         // 1 = resting in book, 0 = free/inactive
};

comptime {
    if (@sizeOf(Order) != 48) {
        @compileError("Order must remain 48 bytes for Memory64 arena density");
    }
}

/// Price level entry holding FIFO queue head/tail and aggregate visible/hidden depth.
pub const PriceLevel = struct {
    price: i64,
    head_idx: u32,
    tail_idx: u32,
    order_count: u32,
    visible_qty: u64,
    hidden_qty: u64,
};

/// Stop order resting off-book until last trade crosses `trigger_price`.
pub const StopOrder = struct {
    order_id: u64,
    trigger_price: i64,
    limit_price: i64,
    qty: u32,
    peak_qty: u32,
    firm_id: u16,
    symbol_id: u8,
    side: u8,
    is_market: u8,
    stp_mode: u8,
    active: u8,
};

/// Pegged order tracked per symbol for automatic NBBO repricing.
pub const PegTracker = struct {
    order_slot: u32,
    symbol_id: u8,
    is_mid: u8,
    side: u8,
    active: u8,
    limit_cap: i64,
};

/// Incoming order request passed to the matching engine.
pub const OrderReq = struct {
    order_id: u64,
    symbol_id: u8,
    side: Side,
    kind: OrderKind,
    tif: TimeInForce,
    stp_mode: StpMode,
    firm_id: u16,
    price: i64,
    trigger_price: i64,
    qty: u32,
    peak_qty: u32,
};

/// Execution & risk telemetry counters per symbol.
pub const SymbolMetrics = struct {
    trades: u64 = 0,
    volume: u64 = 0,
    notional: i64 = 0,
    iceberg_replenishes: u64 = 0,
    stp_events: u64 = 0,
    stop_triggers: u64 = 0,
    peg_reprices: u64 = 0,
    fok_rejects: u64 = 0,
    cancels: u64 = 0,
    modifies: u64 = 0,
    resting_orders: u64 = 0,
    last_trade_price: i64 = 0,
};
