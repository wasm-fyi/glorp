///|
pub const NUM_COLORS : Int = 5
pub const NUM_RANKS : Int = 5
pub const NUM_CARD_TYPES : Int = 25
pub const ALL_CARDS_MASK : UInt = 0x1FFFFFFU // 25 bits

///|
pub fn card_id(color : Int, rank_idx : Int) -> Int {
  color * NUM_RANKS + rank_idx
}

///|
pub fn card_color(id : Int) -> Int {
  id / NUM_RANKS
}

///|
pub fn card_rank(id : Int) -> Int {
  id % NUM_RANKS // 0..4 representing ranks 1..5
}

///|
pub fn card_multiplicity(rank_idx : Int) -> Int {
  if rank_idx == 0 {
    3
  } else if rank_idx == 4 {
    1
  } else {
    2
  }
}

///|
pub fn color_mask(color : Int) -> UInt {
  0x1FU << (color * NUM_RANKS)
}

///|
pub fn rank_mask(rank_idx : Int) -> UInt {
  let mut m = 0U
  for c = 0; c < NUM_COLORS; c = c + 1 {
    m = m | (1U << (c * NUM_RANKS + rank_idx))
  }
  m
}

///|
pub struct SplitMix64 {
  mut state : UInt64
}

///|
pub fn SplitMix64::new(seed : UInt64) -> SplitMix64 {
  { state: seed }
}

///|
pub fn SplitMix64::next(self : SplitMix64) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///|
pub fn build_shuffled_deck(seed : UInt64) -> Array[Int] {
  let deck : Array[Int] = []
  for c = 0; c < NUM_COLORS; c = c + 1 {
    for r = 0; r < NUM_RANKS; r = r + 1 {
      let mult = card_multiplicity(r)
      for _k = 0; _k < mult; _k = _k + 1 {
        deck.push(card_id(c, r))
      }
    }
  }
  let rng = SplitMix64::new(seed)
  for i = deck.length() - 1; i > 0; i = i - 1 {
    let j = (rng.next() % (i + 1).to_uint64()).to_int()
    let tmp = deck[i]
    deck[i] = deck[j]
    deck[j] = tmp
  }
  deck
}
