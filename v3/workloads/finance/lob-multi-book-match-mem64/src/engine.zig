const std = @import("std");
const types = @import("types.zig");
const arena_mod = @import("arena.zig");
const btree_mod = @import("btree.zig");

const NUM_SYMBOLS = types.NUM_SYMBOLS;
const NULL_IDX = types.NULL_IDX;
const MAX_STOP_ORDERS = types.MAX_STOP_ORDERS;
const MAX_PEG_ORDERS = types.MAX_PEG_ORDERS;
const Side = types.Side;
const OrderKind = types.OrderKind;
const TimeInForce = types.TimeInForce;
const StpMode = types.StpMode;
const Order = types.Order;
const OrderReq = types.OrderReq;
const StopOrder = types.StopOrder;
const PegTracker = types.PegTracker;
const SymbolMetrics = types.SymbolMetrics;
const OrderArena = arena_mod.OrderArena;
const BTreePool = btree_mod.BTreePool;
const PriceBTree = btree_mod.PriceBTree;
const KeyVal = btree_mod.KeyVal;

pub const SymbolBook = struct {
    bids: PriceBTree = .{},
    asks: PriceBTree = .{},
    metrics: SymbolMetrics = .{},
    best_bid_cache: i64 = 0,
    best_ask_cache: i64 = std.math.maxInt(i64),
};

/// Multi-Symbol L3 Exchange Matching Engine in Memory64.
/// Supports 1M+ resting orders, price-time priority, iceberg hidden replenishment,
/// midpoint & primary pegged orders, cascading stop-limit / stop-market triggers,
/// 4 Self-Trade Prevention modes, IOC/FOK, and Blake3 execution-tape hashing.
pub const MatchingEngine = struct {
    arena: OrderArena,
    btree_pool: BTreePool,
    books: [NUM_SYMBOLS]SymbolBook,

    stops: [MAX_STOP_ORDERS]StopOrder,
    stop_count: usize,

    pegs: [MAX_PEG_ORDERS]PegTracker,
    peg_count: usize,

    // Pending triggered stops queue (prevents unbounded recursion during cascades)
    trigger_queue: [256]OrderReq,
    trigger_head: usize,
    trigger_tail: usize,

    // Tamper-evident Blake3 execution tape hasher (`std.crypto.hash.Blake3`)
    tape_hasher: std.crypto.hash.Blake3,
    tape_seq: u64,

    pub fn reset(self: *MatchingEngine) void {
        self.arena.reset();
        self.btree_pool.reset();
        for (&self.books) |*b| {
            b.* = .{};
        }
        self.stop_count = 0;
        self.peg_count = 0;
        self.trigger_head = 0;
        self.trigger_tail = 0;
        self.tape_hasher = std.crypto.hash.Blake3.init(.{});
        self.tape_seq = 0;
    }

    inline fn recordTradeTape(
        self: *MatchingEngine,
        sym: u8,
        price: i64,
        qty: u32,
        buy_id: u64,
        sell_id: u64,
    ) void {
        self.tape_seq += 1;
        // Hash compact 32-byte trade record into streaming Blake3 audit log
        var buf: [32]u8 = undefined;
        std.mem.writeInt(u64, buf[0..8], buy_id ^ self.tape_seq, .little);
        std.mem.writeInt(u64, buf[8..16], sell_id, .little);
        std.mem.writeInt(i64, buf[16..24], price, .little);
        std.mem.writeInt(u32, buf[24..28], qty, .little);
        std.mem.writeInt(u32, buf[28..32], @as(u32, sym), .little);
        self.tape_hasher.update(&buf);
    }

    pub fn refreshBboCache(self: *MatchingEngine, sym: u8) bool {
        const book = &self.books[sym];
        const new_bid = if (book.bids.maxEntry(&self.btree_pool)) |kv| kv.price else 0;
        const new_ask = if (book.asks.minEntry(&self.btree_pool)) |kv| kv.price else std.math.maxInt(i64);
        const changed = (new_bid != book.best_bid_cache) or (new_ask != book.best_ask_cache);
        book.best_bid_cache = new_bid;
        book.best_ask_cache = new_ask;
        return changed;
    }

    fn enqueueTrigger(self: *MatchingEngine, req: OrderReq) void {
        const next_tail = (self.trigger_tail + 1) & 255;
        if (next_tail != self.trigger_head) {
            self.trigger_queue[self.trigger_tail] = req;
            self.trigger_tail = next_tail;
        }
    }

    /// Link an order slot to the tail of its price level (creating level & B-Tree key if needed).
    fn restOrderInBook(self: *MatchingEngine, slot: u32) void {
        const ord = &self.arena.orders[slot];
        const book = &self.books[ord.symbol_id];
        const side_tree = if (ord.side == @intFromEnum(Side.bid)) &book.bids else &book.asks;

        const lvl_idx = side_tree.find(&self.btree_pool, ord.price) orelse blk: {
            const fresh = self.arena.allocLevel(ord.price) orelse return;
            side_tree.insert(&self.btree_pool, ord.price, fresh);
            break :blk fresh;
        };

        const lvl = &self.arena.levels[lvl_idx];
        ord.prev_idx = lvl.tail_idx;
        ord.next_idx = NULL_IDX;
        if (lvl.tail_idx != NULL_IDX) {
            self.arena.orders[lvl.tail_idx].next_idx = slot;
        } else {
            lvl.head_idx = slot;
        }
        lvl.tail_idx = slot;
        lvl.order_count += 1;
        lvl.visible_qty += ord.display_qty;
        lvl.hidden_qty += ord.hidden_qty;

        ord.active = 1;
        self.arena.indexInsert(ord.order_id, slot);
        book.metrics.resting_orders += 1;
    }

    /// Unlink an active resting order from its price level (and prune empty B-Tree level).
    fn unlinkOrderFromBook(self: *MatchingEngine, slot: u32, free_slot: bool) void {
        const ord = &self.arena.orders[slot];
        if (ord.active == 0) return;

        const sym = ord.symbol_id;
        const book = &self.books[sym];
        const side_tree = if (ord.side == @intFromEnum(Side.bid)) &book.bids else &book.asks;

        if (side_tree.find(&self.btree_pool, ord.price)) |lvl_idx| {
            const lvl = &self.arena.levels[lvl_idx];
            if (ord.prev_idx != NULL_IDX) {
                self.arena.orders[ord.prev_idx].next_idx = ord.next_idx;
            } else {
                lvl.head_idx = ord.next_idx;
            }
            if (ord.next_idx != NULL_IDX) {
                self.arena.orders[ord.next_idx].prev_idx = ord.prev_idx;
            } else {
                lvl.tail_idx = ord.prev_idx;
            }

            lvl.order_count -= 1;
            lvl.visible_qty -= ord.display_qty;
            lvl.hidden_qty -= ord.hidden_qty;

            if (lvl.order_count == 0) {
                _ = side_tree.remove(&self.btree_pool, ord.price);
                self.arena.freeLevel(lvl_idx);
            }
        }

        ord.prev_idx = NULL_IDX;
        ord.next_idx = NULL_IDX;
        ord.active = 0;
        book.metrics.resting_orders -= 1;

        if (free_slot) {
            self.arena.indexRemove(ord.order_id);
            self.arena.freeOrder(slot);
        }
    }

    /// Check if enough opposite-side liquidity exists at or better than limit price for FOK.
    fn hasFokLiquidity(self: *const MatchingEngine, req: OrderReq) bool {
        const book = &self.books[req.symbol_id];
        const opp_tree = if (req.side == .bid) &book.asks else &book.bids;
        var levels_buf: [64]KeyVal = undefined;
        const n = opp_tree.collectTop(&self.btree_pool, req.side == .ask, &levels_buf);

        var avail: u64 = 0;
        for (levels_buf[0..n]) |kv| {
            const price_ok = if (req.kind == .market)
                true
            else if (req.side == .bid)
                kv.price <= req.price
            else
                kv.price >= req.price;
            if (!price_ok) break;

            const lvl = &self.arena.levels[kv.level_idx];
            // Scan level orders to exclude own-firm STP orders when checking FOK fillability
            var curr = lvl.head_idx;
            while (curr != NULL_IDX) {
                const rest = &self.arena.orders[curr];
                if (req.stp_mode == .none or rest.firm_id != req.firm_id) {
                    avail += @as(u64, rest.display_qty) + @as(u64, rest.hidden_qty);
                    if (avail >= req.qty) return true;
                }
                curr = rest.next_idx;
            }
        }
        return false;
    }

    /// Compute desired pegged price from current NBBO with limit cap.
    fn computePegPrice(book: *const SymbolBook, side: Side, is_mid: bool, limit_cap: i64) ?i64 {
        if (book.best_bid_cache == 0 or book.best_ask_cache == std.math.maxInt(i64)) return null;
        if (book.best_bid_cache >= book.best_ask_cache) return null;
        var target: i64 = if (is_mid)
            @divTrunc(book.best_bid_cache + book.best_ask_cache, 2)
        else if (side == .bid)
            book.best_bid_cache
        else
            book.best_ask_cache;

        if (side == .bid and target > limit_cap) target = limit_cap;
        if (side == .ask and target < limit_cap) target = limit_cap;
        // Do not cross the opposite BBO when passively re-pegging
        if (side == .bid and target >= book.best_ask_cache) target = book.best_ask_cache - 1;
        if (side == .ask and target <= book.best_bid_cache) target = book.best_bid_cache + 1;
        if (target <= 0) return null;
        return target;
    }

    /// Reprice active pegged orders on symbol `sym` after a top-of-book move.
    fn repricePeggedOrders(self: *MatchingEngine, sym: u8) void {
        const book = &self.books[sym];
        var i: usize = 0;
        while (i < self.peg_count) : (i += 1) {
            const p = &self.pegs[i];
            if (p.active == 0 or p.symbol_id != sym) continue;
            const ord = &self.arena.orders[p.order_slot];
            if (ord.active == 0) {
                p.active = 0;
                continue;
            }
            const side: Side = @enumFromInt(p.side);
            if (computePegPrice(book, side, p.is_mid != 0, p.limit_cap)) |new_px| {
                if (new_px != ord.price) {
                    // Unlink from old price level, update price, re-insert at new level
                    self.unlinkOrderFromBook(p.order_slot, false);
                    ord.price = new_px;
                    self.restOrderInBook(p.order_slot);
                    book.metrics.peg_reprices += 1;
                }
            }
        }
    }

    /// Scan off-book stop orders on `sym` triggered by `last_px`.
    fn checkStopTriggers(self: *MatchingEngine, sym: u8, last_px: i64) void {
        const book = &self.books[sym];
        var i: usize = 0;
        while (i < self.stop_count) : (i += 1) {
            const st = &self.stops[i];
            if (st.active == 0 or st.symbol_id != sym) continue;
            const triggered = if (st.side == @intFromEnum(Side.bid))
                last_px >= st.trigger_price
            else
                last_px <= st.trigger_price;
            if (triggered) {
                @branchHint(.unlikely);
                st.active = 0;
                book.metrics.stop_triggers += 1;
                self.enqueueTrigger(.{
                    .order_id = st.order_id,
                    .symbol_id = st.symbol_id,
                    .side = @enumFromInt(st.side),
                    .kind = if (st.is_market != 0) .market else .limit,
                    .tif = if (st.is_market != 0) .ioc else .gtc,
                    .stp_mode = @enumFromInt(st.stp_mode),
                    .firm_id = st.firm_id,
                    .price = st.limit_price,
                    .trigger_price = 0,
                    .qty = st.qty,
                    .peak_qty = st.peak_qty,
                });
            }
        }
    }

    /// Submit an order request and process any resulting stop-trigger cascades.
    pub fn submitOrder(self: *MatchingEngine, req: OrderReq) void {
        self.processSingleOrder(req, true);
        // Drain cascaded stop triggers iteratively
        var guard: usize = 0;
        while (self.trigger_head != self.trigger_tail and guard < 64) : (guard += 1) {
            const next_req = self.trigger_queue[self.trigger_head];
            self.trigger_head = (self.trigger_head + 1) & 255;
            self.processSingleOrder(next_req, true);
        }
    }

    /// Fast bulk-seeding path for building initial 1M+ resting order depth cleanly.
    pub fn seedRestingOrder(self: *MatchingEngine, req: OrderReq) void {
        const slot = self.arena.allocOrder() orelse return;
        const is_ice = req.kind == .iceberg and req.peak_qty > 0 and req.peak_qty < req.qty;
        const disp = if (is_ice) req.peak_qty else req.qty;
        const hid = if (is_ice) req.qty - req.peak_qty else 0;
        self.arena.orders[slot] = .{
            .order_id = req.order_id,
            .price = req.price,
            .prev_idx = NULL_IDX,
            .next_idx = NULL_IDX,
            .display_qty = disp,
            .hidden_qty = hid,
            .peak_qty = if (is_ice) req.peak_qty else req.qty,
            .limit_cap_off = 0,
            .firm_id = req.firm_id,
            .symbol_id = req.symbol_id,
            .side = @intFromEnum(req.side),
            .kind = @intFromEnum(req.kind),
            .tif = @intFromEnum(req.tif),
            .stp_mode = @intFromEnum(req.stp_mode),
            .active = 0,
        };
        self.restOrderInBook(slot);
    }

    fn processSingleOrder(self: *MatchingEngine, req_in: OrderReq, allow_triggers: bool) void {
        var req = req_in;
        const sym = req.symbol_id;
        const book = &self.books[sym];

        // 1. Handle Stop-Limit / Stop-Market resting off-book until triggered
        if (req.kind == .stop_limit or req.kind == .stop_market) {
            const already_triggered = if (book.metrics.last_trade_price != 0)
                (if (req.side == .bid)
                    book.metrics.last_trade_price >= req.trigger_price
                else
                    book.metrics.last_trade_price <= req.trigger_price)
            else
                false;

            if (!already_triggered) {
                if (self.stop_count < MAX_STOP_ORDERS) {
                    self.stops[self.stop_count] = .{
                        .order_id = req.order_id,
                        .trigger_price = req.trigger_price,
                        .limit_price = req.price,
                        .qty = req.qty,
                        .peak_qty = req.peak_qty,
                        .firm_id = req.firm_id,
                        .symbol_id = sym,
                        .side = @intFromEnum(req.side),
                        .is_market = if (req.kind == .stop_market) 1 else 0,
                        .stp_mode = @intFromEnum(req.stp_mode),
                        .active = 1,
                    };
                    self.stop_count += 1;
                }
                return;
            }
            // Immediately triggered
            req.kind = if (req.kind == .stop_market) .market else .limit;
            book.metrics.stop_triggers += 1;
        }

        // 2. Resolve Pegged orders against current NBBO
        var track_peg = false;
        const peg_limit_cap = req.price;
        if (req.kind == .peg_mid or req.kind == .peg_primary) {
            _ = self.refreshBboCache(sym);
            if (computePegPrice(book, req.side, req.kind == .peg_mid, peg_limit_cap)) |px| {
                req.price = px;
                track_peg = true;
            } else {
                return;
            }
        }

        // 3. FOK pre-check
        if (req.tif == .fok) {
            if (!self.hasFokLiquidity(req)) {
                book.metrics.fok_rejects += 1;
                return;
            }
        }

        // 4. Aggressive price-time priority matching loop
        var rem_qty: u32 = req.qty;
        var cancel_incoming = false;
        const opp_tree = if (req.side == .bid) &book.asks else &book.bids;
        var traded_any = false;
        var last_px: i64 = 0;

        while (rem_qty > 0 and !cancel_incoming) {
            const best_opt = if (req.side == .bid)
                opp_tree.minEntry(&self.btree_pool)
            else
                opp_tree.maxEntry(&self.btree_pool);
            const best = best_opt orelse break;

            const crosses = if (req.kind == .market)
                true
            else if (req.side == .bid)
                req.price >= best.price
            else
                req.price <= best.price;
            if (!crosses) break;

            const lvl_idx = best.level_idx;
            var curr = self.arena.levels[lvl_idx].head_idx;

            while (curr != NULL_IDX and rem_qty > 0 and !cancel_incoming) {
                const rest = &self.arena.orders[curr];
                const next_slot = rest.next_idx;

                // Self-Trade Prevention (STP) check
                if (req.stp_mode != .none and rest.firm_id == req.firm_id) {
                    @branchHint(.unlikely);
                    book.metrics.stp_events += 1;
                    switch (req.stp_mode) {
                        .cancel_newest => {
                            cancel_incoming = true;
                            break;
                        },
                        .cancel_oldest => {
                            self.unlinkOrderFromBook(curr, true);
                            curr = next_slot;
                            continue;
                        },
                        .cancel_both => {
                            self.unlinkOrderFromBook(curr, true);
                            cancel_incoming = true;
                            break;
                        },
                        .decrement_and_cancel => {
                            const rest_tot = rest.display_qty + rest.hidden_qty;
                            if (rem_qty >= rest_tot) {
                                rem_qty -= rest_tot;
                                self.unlinkOrderFromBook(curr, true);
                                curr = next_slot;
                                continue;
                            } else {
                                // Reduce resting order by rem_qty and cancel incoming
                                const lvl = &self.arena.levels[lvl_idx];
                                if (rem_qty <= rest.display_qty) {
                                    rest.display_qty -= rem_qty;
                                    lvl.visible_qty -= rem_qty;
                                } else {
                                    const rem_h = rem_qty - rest.display_qty;
                                    lvl.visible_qty -= rest.display_qty;
                                    rest.display_qty = 0;
                                    rest.hidden_qty -= rem_h;
                                    lvl.hidden_qty -= rem_h;
                                }
                                if (rest.display_qty == 0 and rest.hidden_qty > 0) {
                                    const repl = @min(rest.peak_qty, rest.hidden_qty);
                                    rest.display_qty = repl;
                                    rest.hidden_qty -= repl;
                                    lvl.visible_qty += repl;
                                    lvl.hidden_qty -= repl;
                                    book.metrics.iceberg_replenishes += 1;
                                }
                                rem_qty = 0;
                                cancel_incoming = true;
                                break;
                            }
                        },
                        .none => {},
                    }
                }

                // Execute fill against visible slice of resting order
                const fill_qty = @min(rem_qty, rest.display_qty);
                const trade_px = best.price;
                rem_qty -= fill_qty;
                rest.display_qty -= fill_qty;
                self.arena.levels[lvl_idx].visible_qty -= fill_qty;

                book.metrics.trades += 1;
                book.metrics.volume += fill_qty;
                book.metrics.notional += @as(i64, @intCast(fill_qty)) * trade_px;
                book.metrics.last_trade_price = trade_px;
                last_px = trade_px;
                traded_any = true;

                const buy_id = if (req.side == .bid) req.order_id else rest.order_id;
                const sell_id = if (req.side == .bid) rest.order_id else req.order_id;
                self.recordTradeTape(sym, trade_px, fill_qty, buy_id, sell_id);

                if (rest.display_qty == 0) {
                    if (rest.hidden_qty > 0) {
                        // Iceberg hidden replenishment: reload peak slice & lose FIFO priority!
                        @branchHint(.unlikely);
                        const repl = @min(rest.peak_qty, rest.hidden_qty);
                        const lvl = &self.arena.levels[lvl_idx];
                        rest.display_qty = repl;
                        rest.hidden_qty -= repl;
                        lvl.visible_qty += repl;
                        lvl.hidden_qty -= repl;
                        book.metrics.iceberg_replenishes += 1;

                        // Move replenished iceberg to the tail of the price-level FIFO queue
                        if (curr != lvl.tail_idx) {
                            if (rest.prev_idx != NULL_IDX) {
                                self.arena.orders[rest.prev_idx].next_idx = rest.next_idx;
                            } else {
                                lvl.head_idx = rest.next_idx;
                            }
                            if (rest.next_idx != NULL_IDX) {
                                self.arena.orders[rest.next_idx].prev_idx = rest.prev_idx;
                            }
                            rest.prev_idx = lvl.tail_idx;
                            rest.next_idx = NULL_IDX;
                            self.arena.orders[lvl.tail_idx].next_idx = curr;
                            lvl.tail_idx = curr;
                        }
                        curr = next_slot;
                    } else {
                        // Fully filled resting order -> unlink & free
                        self.unlinkOrderFromBook(curr, true);
                        curr = next_slot;
                        // Stop scanning if level was pruned
                        if (opp_tree.find(&self.btree_pool, trade_px) == null) {
                            break;
                        }
                    }
                } else {
                    break; // Incoming order exhausted
                }
            }
        }

        // 5. Rest remaining quantity for GTC limit/iceberg/pegged orders
        if (rem_qty > 0 and !cancel_incoming and req.kind != .market and req.tif == .gtc) {
            if (self.arena.allocOrder()) |slot| {
                const is_ice = req.kind == .iceberg and req.peak_qty > 0 and req.peak_qty < rem_qty;
                const disp = if (is_ice) req.peak_qty else rem_qty;
                const hid = if (is_ice) rem_qty - req.peak_qty else 0;
                self.arena.orders[slot] = .{
                    .order_id = req.order_id,
                    .price = req.price,
                    .prev_idx = NULL_IDX,
                    .next_idx = NULL_IDX,
                    .display_qty = disp,
                    .hidden_qty = hid,
                    .peak_qty = if (is_ice) req.peak_qty else rem_qty,
                    .limit_cap_off = @as(i32, @truncate(peg_limit_cap - req.price)),
                    .firm_id = req.firm_id,
                    .symbol_id = sym,
                    .side = @intFromEnum(req.side),
                    .kind = @intFromEnum(req.kind),
                    .tif = @intFromEnum(req.tif),
                    .stp_mode = @intFromEnum(req.stp_mode),
                    .active = 0,
                };
                self.restOrderInBook(slot);

                if (track_peg and self.peg_count < MAX_PEG_ORDERS) {
                    self.pegs[self.peg_count] = .{
                        .order_slot = slot,
                        .symbol_id = sym,
                        .is_mid = if (req.kind == .peg_mid) 1 else 0,
                        .side = @intFromEnum(req.side),
                        .active = 1,
                        .limit_cap = peg_limit_cap,
                    };
                    self.peg_count += 1;
                }
            }
        }

        // 6. Refresh BBO cache -> reprice pegged orders if top-of-book moved
        if (self.refreshBboCache(sym)) {
            self.repricePeggedOrders(sym);
            _ = self.refreshBboCache(sym);
        }

        // 7. Trigger resting stop orders if a trade occurred
        if (traded_any and allow_triggers) {
            self.checkStopTriggers(sym, last_px);
        }
    }

    pub fn cancelOrder(self: *MatchingEngine, order_id: u64) bool {
        const slot = self.arena.indexLookup(order_id) orelse return false;
        const ord = &self.arena.orders[slot];
        if (ord.active == 0) return false;
        const sym = ord.symbol_id;
        self.unlinkOrderFromBook(slot, true);
        self.books[sym].metrics.cancels += 1;
        if (self.refreshBboCache(sym)) {
            self.repricePeggedOrders(sym);
            _ = self.refreshBboCache(sym);
        }
        return true;
    }

    /// Modify resting order quantity (in-place if decreasing) or price (re-prioritized).
    pub fn modifyOrder(self: *MatchingEngine, order_id: u64, new_price: i64, new_qty: u32) bool {
        if (new_qty == 0) return self.cancelOrder(order_id);
        const slot = self.arena.indexLookup(order_id) orelse return false;
        const ord = &self.arena.orders[slot];
        if (ord.active == 0) return false;

        const sym = ord.symbol_id;
        const book = &self.books[sym];
        const total_old = ord.display_qty + ord.hidden_qty;

        if (new_price == ord.price and new_qty <= total_old) {
            // Quantity reduction preserves FIFO time priority!
            const side_tree = if (ord.side == @intFromEnum(Side.bid)) &book.bids else &book.asks;
            if (side_tree.find(&self.btree_pool, ord.price)) |lvl_idx| {
                const lvl = &self.arena.levels[lvl_idx];
                const reduce = total_old - new_qty;
                if (reduce <= ord.hidden_qty) {
                    ord.hidden_qty -= reduce;
                    lvl.hidden_qty -= reduce;
                } else {
                    const rem = reduce - ord.hidden_qty;
                    lvl.hidden_qty -= ord.hidden_qty;
                    ord.hidden_qty = 0;
                    ord.display_qty -= rem;
                    lvl.visible_qty -= rem;
                }
                book.metrics.modifies += 1;
                return true;
            }
        }

        // Price change or quantity increase -> cancel & re-submit (loses FIFO priority)
        const req = OrderReq{
            .order_id = ord.order_id,
            .symbol_id = sym,
            .side = @enumFromInt(ord.side),
            .kind = @enumFromInt(ord.kind),
            .tif = @enumFromInt(ord.tif),
            .stp_mode = @enumFromInt(ord.stp_mode),
            .firm_id = ord.firm_id,
            .price = new_price,
            .trigger_price = 0,
            .qty = new_qty,
            .peak_qty = ord.peak_qty,
        };
        self.unlinkOrderFromBook(slot, true);
        book.metrics.modifies += 1;
        self.submitOrder(req);
        return true;
    }

    /// Finalize Blake3 audit digest over the execution tape + final L1/L2 snapshots
    /// and strict exchange invariant verification (no crossed books!).
    pub fn finalizeDigest(self: *MatchingEngine) u64 {
        var summary: [128]u8 = undefined;
        var total_resting: u64 = 0;

        for (0..NUM_SYMBOLS) |s| {
            const book = &self.books[s];
            const m = &book.metrics;
            total_resting += m.resting_orders;

            const best_bid = if (book.bids.maxEntry(&self.btree_pool)) |kv| kv.price else 0;
            const best_ask = if (book.asks.minEntry(&self.btree_pool)) |kv| kv.price else std.math.maxInt(i64);

            // Invariant: book must NEVER be crossed
            if (best_bid != 0 and best_ask != std.math.maxInt(i64) and best_bid >= best_ask) {
                @trap();
            }

            std.mem.writeInt(u64, summary[0..8], m.trades, .little);
            std.mem.writeInt(u64, summary[8..16], m.volume, .little);
            std.mem.writeInt(i64, summary[16..24], m.notional, .little);
            std.mem.writeInt(u64, summary[24..32], m.iceberg_replenishes, .little);
            std.mem.writeInt(u64, summary[32..40], m.stp_events, .little);
            std.mem.writeInt(u64, summary[40..48], m.stop_triggers, .little);
            std.mem.writeInt(u64, summary[48..56], m.peg_reprices, .little);
            std.mem.writeInt(u64, summary[56..64], m.fok_rejects, .little);
            std.mem.writeInt(u64, summary[64..72], m.cancels, .little);
            std.mem.writeInt(u64, summary[72..80], m.modifies, .little);
            std.mem.writeInt(u64, summary[80..88], m.resting_orders, .little);
            std.mem.writeInt(i64, summary[88..96], best_bid, .little);
            std.mem.writeInt(i64, summary[96..104], best_ask, .little);
            std.mem.writeInt(u64, summary[104..112], book.bids.level_count, .little);
            std.mem.writeInt(u64, summary[112..120], book.asks.level_count, .little);
            std.mem.writeInt(i64, summary[120..128], m.last_trade_price, .little);
            self.tape_hasher.update(&summary);

            // Also hash top-5 L2 depth snapshots per side
            var top_bids: [5]KeyVal = undefined;
            const nb = book.bids.collectTop(&self.btree_pool, true, &top_bids);
            for (top_bids[0..nb]) |kv| {
                const lvl = &self.arena.levels[kv.level_idx];
                var lbuf: [24]u8 = undefined;
                std.mem.writeInt(i64, lbuf[0..8], kv.price, .little);
                std.mem.writeInt(u64, lbuf[8..16], lvl.visible_qty, .little);
                std.mem.writeInt(u64, lbuf[16..24], lvl.hidden_qty, .little);
                self.tape_hasher.update(&lbuf);
            }
            var top_asks: [5]KeyVal = undefined;
            const na = book.asks.collectTop(&self.btree_pool, false, &top_asks);
            for (top_asks[0..na]) |kv| {
                const lvl = &self.arena.levels[kv.level_idx];
                var lbuf: [24]u8 = undefined;
                std.mem.writeInt(i64, lbuf[0..8], kv.price, .little);
                std.mem.writeInt(u64, lbuf[8..16], lvl.visible_qty, .little);
                std.mem.writeInt(u64, lbuf[16..24], lvl.hidden_qty, .little);
                self.tape_hasher.update(&lbuf);
            }
        }

        // Invariant: arena live count must exactly equal sum of per-symbol resting orders
        if (total_resting != self.arena.live_count) {
            @trap();
        }

        var hash_out: [32]u8 = undefined;
        self.tape_hasher.final(&hash_out);
        return std.hash.Wyhash.hash(0x4C4F42_6D656D36, &hash_out);
    }
};
