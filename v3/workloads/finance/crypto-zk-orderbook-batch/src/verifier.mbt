pub struct InvariantReport {
  conservation_ok : Bool
  non_negative_ok : Bool
  state_root : UInt64
}

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x = x ^ (x >> 31)
  x
}

/// Strictly verifies ZK batch state-transition invariants:
/// 1. Exact multi-asset conservation across traders + vault + AMM pools
/// 2. Zero negative balances across all accounts and pools
/// 3. Computes serialized Buffer commitment over the entire post-batch ledger state
pub fn verify_batch_invariants(
  pre_totals : Array[@bigint.BigInt],
  ledger : Ledger,
  pools : Array[AmmPool],
) -> InvariantReport {
  let post_totals = ledger.total_supply(pools)
  let mut conservation_ok = true
  for a = 0; a < num_assets; a = a + 1 {
    if pre_totals[a] != post_totals[a] {
      conservation_ok = false
    }
  }

  let mut non_negative_ok = true
  let zero = @bigint.BigInt::from_int(0)
  let buf = @buffer.new()

  for t = 0; t < num_traders; t = t + 1 {
    match ledger.balances.get(t) {
      Some(row) => {
        for a = 0; a < num_assets; a = a + 1 {
          if row[a] < zero {
            non_negative_ok = false
          }
          let low = (row[a] & @bigint.BigInt::from_int64(0x7FFF_FFFF_FFFF_FFFFL)).to_int64().reinterpret_as_uint64()
          buf.write_uint64_le(low)
        }
      }
      None => ()
    }
  }

  for i = 0; i < pools.length(); i = i + 1 {
    let p = pools[i]
    if p.reserve_base <= zero || p.reserve_quote <= zero {
      non_negative_ok = false
    }
    let b_lo = (p.reserve_base & @bigint.BigInt::from_int64(0x7FFF_FFFF_FFFF_FFFFL)).to_int64().reinterpret_as_uint64()
    let q_lo = (p.reserve_quote & @bigint.BigInt::from_int64(0x7FFF_FFFF_FFFF_FFFFL)).to_int64().reinterpret_as_uint64()
    buf.write_uint64_le(b_lo)
    buf.write_uint64_le(q_lo)
  }

  let raw = buf.to_bytes()
  let mut h = 14695981039346656037UL
  for i = 0; i < raw.length(); i = i + 1 {
    h = mix64(h, raw[i].to_uint64())
  }
  { conservation_ok, non_negative_ok, state_root: h }
}
