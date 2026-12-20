pub const MAX_SYMBOLS: usize = 16;
pub const ORDER_CAP: usize = 4096; // Power of 2 open-addressing hash map

#[derive(Copy, Clone)]
pub struct OrderSlot {
    pub order_ref: u64,
    pub stock_locate: u16,
    pub side: u8,
    pub state: u8, // 0 = empty, 1 = occupied, 2 = tombstone
    pub shares: u32,
    pub price: u32,
}

impl OrderSlot {
    pub const fn empty() -> Self {
        Self {
            order_ref: 0,
            stock_locate: 0,
            side: 0,
            state: 0,
            shares: 0,
            price: 0,
        }
    }
}

#[derive(Copy, Clone)]
pub struct SymbolStats {
    pub ticker: [u8; 8],
    pub add_count: u32,
    pub exec_count: u32,
    pub cancel_count: u32,
    pub replace_count: u32,
    pub trade_count: u32,
    pub trading_state: u8,
    pub buy_resting: u64,
    pub sell_resting: u64,
    pub exec_volume: u64,
    pub notional_4dec: u64,
    pub last_price: u32,
    pub last_ts_ns: u64,
}

impl SymbolStats {
    pub const fn empty() -> Self {
        Self {
            ticker: [b' '; 8],
            add_count: 0,
            exec_count: 0,
            cancel_count: 0,
            replace_count: 0,
            trade_count: 0,
            trading_state: b'T',
            buy_resting: 0,
            sell_resting: 0,
            exec_volume: 0,
            notional_4dec: 0,
            last_price: 0,
            last_ts_ns: 0,
        }
    }
}

pub struct OrderStatsMap {
    pub orders: [OrderSlot; ORDER_CAP],
    pub symbols: [SymbolStats; MAX_SYMBOLS],
    pub active_orders: u32,
}

impl OrderStatsMap {
    pub const fn new() -> Self {
        Self {
            orders: [OrderSlot::empty(); ORDER_CAP],
            symbols: [SymbolStats::empty(); MAX_SYMBOLS],
            active_orders: 0,
        }
    }

    pub fn reset(&mut self) {
        let mut i = 0;
        while i < ORDER_CAP {
            self.orders[i] = OrderSlot::empty();
            i += 1;
        }
        let mut s = 0;
        while s < MAX_SYMBOLS {
            self.symbols[s] = SymbolStats::empty();
            s += 1;
        }
        self.active_orders = 0;
    }

    #[inline(always)]
    fn hash_ref(order_ref: u64) -> usize {
        let mut x = order_ref.wrapping_mul(0x9e3779b97f4a7c15);
        x ^= x >> 30;
        x = x.wrapping_mul(0xbf58476d1ce4e5b9);
        (x as usize) & (ORDER_CAP - 1)
    }

    fn find_slot(&self, order_ref: u64) -> Option<usize> {
        let mask = ORDER_CAP - 1;
        let mut idx = Self::hash_ref(order_ref);
        let mut probe = 0;
        while probe < ORDER_CAP {
            let s = &self.orders[idx];
            if s.state == 0 {
                return None;
            }
            if s.state == 1 && s.order_ref == order_ref {
                return Some(idx);
            }
            idx = (idx + 1) & mask;
            probe += 1;
        }
        None
    }

    pub fn insert_order(
        &mut self,
        order_ref: u64,
        stock_locate: u16,
        side: u8,
        shares: u32,
        price: u32,
        ts_ns: u64,
    ) {
        let mask = ORDER_CAP - 1;
        let mut idx = Self::hash_ref(order_ref);
        let mut first_tombstone: Option<usize> = None;
        let mut probe = 0;

        while probe < ORDER_CAP {
            let st = self.orders[idx].state;
            if st == 0 {
                let dst = first_tombstone.unwrap_or(idx);
                self.orders[dst] = OrderSlot {
                    order_ref,
                    stock_locate,
                    side,
                    state: 1,
                    shares,
                    price,
                };
                self.active_orders += 1;
                break;
            } else if st == 2 && first_tombstone.is_none() {
                first_tombstone = Some(idx);
            } else if st == 1 && self.orders[idx].order_ref == order_ref {
                self.orders[idx].shares = shares;
                self.orders[idx].price = price;
                break;
            }
            idx = (idx + 1) & mask;
            probe += 1;
        }

        let sym_idx = (stock_locate as usize) % MAX_SYMBOLS;
        let sym = &mut self.symbols[sym_idx];
        sym.add_count += 1;
        sym.last_ts_ns = ts_ns;
        if side == b'B' {
            sym.buy_resting += shares as u64;
        } else {
            sym.sell_resting += shares as u64;
        }
    }

    pub fn execute_order(&mut self, order_ref: u64, exec_shares: u32, override_price: u32, ts_ns: u64) -> u32 {
        if let Some(idx) = self.find_slot(order_ref) {
            let slot = self.orders[idx];
            let actual = if exec_shares <= slot.shares { exec_shares } else { slot.shares };
            let fill_px = if override_price > 0 { override_price } else { slot.price };

            let sym_idx = (slot.stock_locate as usize) % MAX_SYMBOLS;
            let sym = &mut self.symbols[sym_idx];
            sym.exec_count += 1;
            sym.exec_volume += actual as u64;
            sym.notional_4dec = sym.notional_4dec.wrapping_add((actual as u64).wrapping_mul(fill_px as u64));
            sym.last_price = fill_px;
            sym.last_ts_ns = ts_ns;

            if slot.side == b'B' {
                sym.buy_resting = sym.buy_resting.saturating_sub(actual as u64);
            } else {
                sym.sell_resting = sym.sell_resting.saturating_sub(actual as u64);
            }

            if actual >= slot.shares {
                self.orders[idx].state = 2;
                self.orders[idx].shares = 0;
                self.active_orders = self.active_orders.saturating_sub(1);
            } else {
                self.orders[idx].shares -= actual;
            }
            fill_px
        } else {
            0
        }
    }

    pub fn cancel_order(&mut self, order_ref: u64, cancel_shares: u32, ts_ns: u64) {
        if let Some(idx) = self.find_slot(order_ref) {
            let slot = self.orders[idx];
            let actual = if cancel_shares <= slot.shares { cancel_shares } else { slot.shares };

            let sym_idx = (slot.stock_locate as usize) % MAX_SYMBOLS;
            let sym = &mut self.symbols[sym_idx];
            sym.cancel_count += 1;
            sym.last_ts_ns = ts_ns;
            if slot.side == b'B' {
                sym.buy_resting = sym.buy_resting.saturating_sub(actual as u64);
            } else {
                sym.sell_resting = sym.sell_resting.saturating_sub(actual as u64);
            }

            if actual >= slot.shares {
                self.orders[idx].state = 2;
                self.orders[idx].shares = 0;
                self.active_orders = self.active_orders.saturating_sub(1);
            } else {
                self.orders[idx].shares -= actual;
            }
        }
    }

    pub fn delete_order(&mut self, order_ref: u64, ts_ns: u64) {
        if let Some(idx) = self.find_slot(order_ref) {
            let slot = self.orders[idx];
            let sym_idx = (slot.stock_locate as usize) % MAX_SYMBOLS;
            let sym = &mut self.symbols[sym_idx];
            sym.cancel_count += 1;
            sym.last_ts_ns = ts_ns;
            if slot.side == b'B' {
                sym.buy_resting = sym.buy_resting.saturating_sub(slot.shares as u64);
            } else {
                sym.sell_resting = sym.sell_resting.saturating_sub(slot.shares as u64);
            }
            self.orders[idx].state = 2;
            self.orders[idx].shares = 0;
            self.active_orders = self.active_orders.saturating_sub(1);
        }
    }

    pub fn replace_order(
        &mut self,
        orig_ref: u64,
        new_ref: u64,
        new_shares: u32,
        new_price: u32,
        ts_ns: u64,
    ) {
        if let Some(idx) = self.find_slot(orig_ref) {
            let slot = self.orders[idx];
            let sym_idx = (slot.stock_locate as usize) % MAX_SYMBOLS;
            {
                let sym = &mut self.symbols[sym_idx];
                sym.replace_count += 1;
                sym.last_ts_ns = ts_ns;
                if slot.side == b'B' {
                    sym.buy_resting = sym.buy_resting.saturating_sub(slot.shares as u64);
                } else {
                    sym.sell_resting = sym.sell_resting.saturating_sub(slot.shares as u64);
                }
            }
            self.orders[idx].state = 2;
            self.orders[idx].shares = 0;
            self.active_orders = self.active_orders.saturating_sub(1);

            self.insert_order(new_ref, slot.stock_locate, slot.side, new_shares, new_price, ts_ns);
            // insert_order incremented add_count; adjust so replace doesn't double-count as add
            self.symbols[sym_idx].add_count = self.symbols[sym_idx].add_count.saturating_sub(1);
        }
    }
}
