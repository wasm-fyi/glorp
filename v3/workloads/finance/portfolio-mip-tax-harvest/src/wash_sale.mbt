// ============================================================================
// IRS Section 1091 30-Day Wash-Sale Engine & Equivalence-Group Blacklist
// ============================================================================

priv struct WashSaleLedger {
  purchases : Array[PurchaseEvent]
  group_blacklist_until : @hashmap.HashMap[Int, Int]
  recent_queue : @deque.Deque[PurchaseEvent]
}

fn WashSaleLedger::new(initial : Array[PurchaseEvent]) -> WashSaleLedger {
  let q : @deque.Deque[PurchaseEvent] = @deque.Deque::new()
  for i = 0; i < initial.length(); i = i + 1 {
    q.push_back(initial[i])
  }
  {
    purchases: initial,
    group_blacklist_until: @hashmap.HashMap::new(),
    recent_queue: q,
  }
}

fn WashSaleLedger::prune_before(self : WashSaleLedger, min_day : Int) -> Unit {
  while true {
    match self.recent_queue.front() {
      Some(ev) =>
        if ev.day < min_day {
          let _ = self.recent_queue.pop_front()
        } else {
          break
        }
      None => break
    }
  }
}

fn WashSaleLedger::record_buy(
  self : WashSaleLedger,
  day : Int,
  sec : Security,
  account : AccountKind,
  shares : Double
) -> Unit {
  let ev : PurchaseEvent = {
    day,
    sec_id: sec.id,
    equiv_group: sec.equiv_group,
    account,
    shares,
    wash_consumed: 0.0,
  }
  self.purchases.push(ev)
  self.recent_queue.push_back(ev)
}

fn WashSaleLedger::is_group_blacklisted(
  self : WashSaleLedger,
  equiv_group : Int,
  day : Int
) -> Bool {
  match self.group_blacklist_until.get(equiv_group) {
    Some(until_day) => day <= until_day
    None => false
  }
}

fn WashSaleLedger::blacklist_group(
  self : WashSaleLedger,
  equiv_group : Int,
  until_day : Int
) -> Unit {
  let cur = match self.group_blacklist_until.get(equiv_group) {
    Some(d) => if d > until_day { d } else { until_day }
    None => until_day
  }
  self.group_blacklist_until.set(equiv_group, cur)
}

// Compute disallowed wash-sale shares against any replacement buy within [day-30, day+30]
// across all accounts (including cross-account IRA buys per IRS Rev. Rul. 2008-5).
fn WashSaleLedger::apply_lookback_wash(
  self : WashSaleLedger,
  sale_day : Int,
  equiv_group : Int,
  sold_shares : Double,
  loss_per_share : Double,
  forest : Array[Array[TaxLot]]
) -> Double {
  self.prune_before(sale_day - 30)
  let mut rem_tainted = sold_shares
  let mut disallowed_dollars = 0.0

  for i = 0; i < self.purchases.length(); i = i + 1 {
    if rem_tainted <= 1.0e-9 {
      break
    }
    let p = self.purchases[i]
    let dt = sale_day - p.day
    if dt >= -30 && dt <= 30 && p.equiv_group == equiv_group {
      let avail = p.shares - p.wash_consumed
      if avail > 1.0e-9 {
        let matched = if avail < rem_tainted { avail } else { rem_tainted }
        p.wash_consumed = p.wash_consumed + matched
        rem_tainted = rem_tainted - matched
        disallowed_dollars = disallowed_dollars + matched * loss_per_share

        // Adjust cost basis upward on matching open Taxable lots in same security
        if p.account == AccountKind::Taxable {
          let lots = forest[p.sec_id]
          let mut to_adj = matched
          for k = 0; k < lots.length(); k = k + 1 {
            if to_adj <= 1.0e-9 {
              break
            }
            let lot = lots[k]
            if lot.account == AccountKind::Taxable && lot.acq_day == p.day {
              let adj_sh = if lot.shares < to_adj { lot.shares } else { to_adj }
              lot.cost_basis_per_share = lot.cost_basis_per_share +
                (loss_per_share * adj_sh) / lot.shares
              lot.wash_adjusted = true
              to_adj = to_adj - adj_sh
            }
          }
        }
      }
    }
  }
  disallowed_dollars
}

// Compute fraction of shares already exposed to a 30-day lookback purchase
fn WashSaleLedger::lookback_tainted_shares(
  self : WashSaleLedger,
  sale_day : Int,
  equiv_group : Int
) -> Double {
  let mut tainted = 0.0
  for i = 0; i < self.purchases.length(); i = i + 1 {
    let p = self.purchases[i]
    let dt = sale_day - p.day
    if dt >= 0 && dt <= 30 && p.equiv_group == equiv_group {
      let avail = p.shares - p.wash_consumed
      if avail > 0.0 {
        tainted = tainted + avail
      }
    }
  }
  tainted
}
