pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xCBF29CE484222325UL
  let mut batch = 0
  while batch < 3 {
    let seed = 0x5749465432303236UL ^ (batch.to_uint64() * 0x9E3779B97F4A7C15UL)
    let stream = synthesize_swift_batch(96, seed)
    let res = reconcile_swift_stream(stream)
    // Assert zero balance breaks (all generated MT940s must reconcile internally & pass CHK)
    if res.balance_breaks != 0 {
      return 0xDEAD0000UL | res.balance_breaks.to_uint64()
    }
    h = (h ^ res.digest) * 1099511628211UL
    h = h ^ (h >> 29)
    batch = batch + 1
  }
  h
}
