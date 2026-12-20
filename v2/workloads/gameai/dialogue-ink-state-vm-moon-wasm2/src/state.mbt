///|
pub struct FactBitset {
  words : FixedArray[UInt64]
}

///|
pub fn FactBitset::new() -> FactBitset {
  { words: FixedArray::make(4, 0UL) }
}

///|
pub fn FactBitset::set(self : FactBitset, id : Int) -> Unit {
  if id >= 0 && id < 256 {
    let w = id >> 6
    let b = id & 63
    self.words[w] = self.words[w] | (1UL << b)
  }
}

///|
pub fn FactBitset::clear(self : FactBitset, id : Int) -> Unit {
  if id >= 0 && id < 256 {
    let w = id >> 6
    let b = id & 63
    self.words[w] = self.words[w] & (1UL << b).lnot()
  }
}

///|
pub fn FactBitset::has(self : FactBitset, id : Int) -> Bool {
  if id >= 0 && id < 256 {
    let w = id >> 6
    let b = id & 63
    (self.words[w] & (1UL << b)) != 0UL
  } else {
    false
  }
}

///|
pub fn FactBitset::digest(self : FactBitset) -> UInt64 {
  let mut h = 14695981039346656037UL
  for i = 0; i < 4; i = i + 1 {
    h = (h ^ self.words[i]) * 1099511628211UL
  }
  h
}

///|
pub struct WorldState {
  facts : FactBitset
  vars : @hashmap.HashMap[String, Int]
  visits : @hashmap.HashMap[String, Int]
  history : @deque.Deque[Int]
  mut turn : Int
}

///|
pub fn WorldState::new() -> WorldState {
  {
    facts: FactBitset::new(),
    vars: @hashmap.HashMap::from_array([], capacity=32),
    visits: @hashmap.HashMap::from_array([], capacity=64),
    history: @deque.Deque::new(capacity=64),
    turn: 0,
  }
}

///|
pub fn WorldState::set_fact(self : WorldState, id : Int) -> Unit {
  self.facts.set(id)
}

///|
pub fn WorldState::clear_fact(self : WorldState, id : Int) -> Unit {
  self.facts.clear(id)
}

///|
pub fn WorldState::has_fact(self : WorldState, id : Int) -> Bool {
  self.facts.has(id)
}

///|
pub fn WorldState::get_var(self : WorldState, key : String) -> Int {
  self.vars.get_or_default(key, 0)
}

///|
pub fn WorldState::set_var(self : WorldState, key : String, v : Int) -> Unit {
  self.vars.set(key, v)
}

///|
pub fn WorldState::get_visits(self : WorldState, knot : String) -> Int {
  self.visits.get_or_default(knot, 0)
}

///|
pub fn WorldState::inc_visit(self : WorldState, knot : String) -> Int {
  let next = self.get_visits(knot) + 1
  self.visits.set(knot, next)
  next
}
