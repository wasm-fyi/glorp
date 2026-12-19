///|
pub const N_TAXA : Int = 18

///|
pub fn all_taxa_mask() -> UInt {
  (1U << N_TAXA) - 1U
}

///|
pub fn popcount_u32(v : UInt) -> Int {
  let mut x = v
  x = x - ((x >> 1) & 0x55555555U)
  x = (x & 0x33333333U) + ((x >> 2) & 0x33333333U)
  x = (x + (x >> 4)) & 0x0F0F0F0FU
  ((x * 0x01010101U) >> 24).reinterpret_as_int()
}

///|
pub fn canonical_bipartition(clade : UInt, observed : UInt) -> UInt {
  let comp = observed ^ clade
  if clade < comp {
    clade
  } else {
    comp
  }
}

///|
pub struct SplitMix {
  mut state : UInt64
}

///|
pub fn SplitMix::new(seed : UInt64) -> SplitMix {
  { state: seed }
}

///|
pub fn SplitMix::next_u64(self : SplitMix) -> UInt64 {
  self.state = self.state + 0x9E3779B97F4A7C15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
pub fn SplitMix::next_f64(self : SplitMix) -> Double {
  let v = (self.next_u64() >> 11).to_double()
  v * (1.0 / 9007199254740992.0)
}

///|
pub fn SplitMix::next_int(self : SplitMix, bound : Int) -> Int {
  (self.next_u64() % bound.to_uint64()).to_int()
}
