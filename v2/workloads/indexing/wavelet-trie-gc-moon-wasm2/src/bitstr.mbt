// Variable-length binary string representation and LCP helpers

pub struct BitString {
  bits : Array[Int] // each element is 0 or 1
}

pub fn BitString::empty() -> BitString {
  { bits: [] }
}

pub fn BitString::from_array(arr : Array[Int]) -> BitString {
  { bits: arr }
}

pub fn BitString::len(self : BitString) -> Int {
  self.bits.length()
}

pub fn BitString::get(self : BitString, i : Int) -> Int {
  self.bits[i]
}

pub fn BitString::slice(self : BitString, start : Int, end : Int) -> BitString {
  let out : Array[Int] = Array(capacity=if end > start { end - start } else { 0 })
  for i = start; i < end; i = i + 1 {
    out.push(self.bits[i])
  }
  { bits: out }
}

pub fn BitString::lcp(self : BitString, other : BitString) -> Int {
  let limit = if self.len() < other.len() { self.len() } else { other.len() }
  let mut i = 0
  while i < limit && self.bits[i] == other.bits[i] {
    i += 1
  }
  i
}

pub fn BitString::equals(self : BitString, other : BitString) -> Bool {
  if self.len() != other.len() {
    return false
  }
  for i = 0; i < self.len(); i = i + 1 {
    if self.bits[i] != other.bits[i] {
      return false
    }
  }
  true
}

pub fn BitString::starts_with(self : BitString, prefix : BitString) -> Bool {
  if prefix.len() > self.len() {
    return false
  }
  for i = 0; i < prefix.len(); i = i + 1 {
    if self.bits[i] != prefix.bits[i] {
      return false
    }
  }
  true
}

pub fn BitString::to_hash(self : BitString) -> UInt64 {
  let mut h = 14695981039346656037UL
  h = (h ^ self.len().to_int64().reinterpret_as_uint64()) * 1099511628211UL
  for i = 0; i < self.len(); i = i + 1 {
    h = (h ^ (self.bits[i] + 1).to_int64().reinterpret_as_uint64()) * 1099511628211UL
  }
  h
}
