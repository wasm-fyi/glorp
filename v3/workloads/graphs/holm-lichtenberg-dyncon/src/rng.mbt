// Deterministic SplitMix64 PRNG and 64-bit checksum mixer

struct Rng {
  mut state : UInt64
}

fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

fn Rng::next_u64(self : Rng) -> UInt64 {
  let z0 = self.state + 0x9e3779b97f4a7c15UL
  self.state = z0
  let z1 = (z0 ^ (z0 >> 30)) * 0xbf58476d1ce4e5b9UL
  let z2 = (z1 ^ (z1 >> 27)) * 0x94d049bb133111ebUL
  z2 ^ (z2 >> 31)
}

fn Rng::next_int(self : Rng, bound : Int) -> Int {
  if bound <= 1 {
    return 0
  }
  let v = (self.next_u64() >> 33).to_int()
  let m = v % bound
  if m < 0 { m + bound } else { m }
}

fn Rng::next_priority(self : Rng) -> Int {
  (self.next_u64() >> 33).to_int()
}

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ (v + 0x9e3779b97f4a7c15UL)) * 0xbf58476d1ce4e5b9UL
  x ^ (x >> 31)
}

fn edge_key(u : Int, v : Int) -> Int64 {
  let (a, b) = if u < v { (u, v) } else { (v, u) }
  (a.to_int64() << 24) | b.to_int64()
}
