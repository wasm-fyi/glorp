///|
/// WasmGC etcd MVCC revision tuple `(main, sub)`, Generation, KeyIndex, and Lease structs.
pub struct Revision {
  main : Int64
  sub : Int64
}

///|
pub fn Revision::new(main : Int64, sub : Int64) -> Revision {
  { main, sub }
}

///|
pub fn Revision::gt(self : Revision, other : Revision) -> Bool {
  if self.main != other.main {
    self.main > other.main
  } else {
    self.sub > other.sub
  }
}

///|
pub fn Revision::ge(self : Revision, other : Revision) -> Bool {
  if self.main != other.main {
    self.main > other.main
  } else {
    self.sub >= other.sub
  }
}

///|
/// Encodes revision as etcd's canonical 17-byte BoltDB key: [main BE 8B]['_'][sub BE 8B]
pub fn Revision::to_bolt_bytes(self : Revision) -> Array[Byte] {
  let out : Array[Byte] = Array::make(17, b'\x00')
  let m = self.main.reinterpret_as_uint64()
  let s = self.sub.reinterpret_as_uint64()
  for i = 0; i < 8; i = i + 1 {
    let shift = (7 - i) * 8
    out[i] = ((m >> shift) & 0xffUL).to_byte()
    out[9 + i] = ((s >> shift) & 0xffUL).to_byte()
  }
  out[8] = b'_'
  out
}

///|
pub fn Revision::from_bolt_bytes(b : Array[Byte], off : Int) -> Revision {
  let mut m = 0UL
  let mut s = 0UL
  for i = 0; i < 8; i = i + 1 {
    m = (m << 8) | b[off + i].to_int().to_uint64()
    s = (s << 8) | b[off + 9 + i].to_int().to_uint64()
  }
  { main: m.reinterpret_as_int64(), sub: s.reinterpret_as_int64() }
}

///|
pub struct Generation {
  mut ver : Int64
  created : Revision
  revs : Array[Revision]
}

///|
pub fn Generation::empty() -> Generation {
  { ver: 0L, created: Revision::new(0L, 0L), revs: [] }
}

///|
pub fn Generation::is_empty(self : Generation) -> Bool {
  self.revs.length() == 0
}

///|
pub struct KeyIndex {
  key : String
  mut modified : Revision
  generations : Array[Generation]
}

///|
pub fn KeyIndex::new(key : String) -> KeyIndex {
  { key, modified: Revision::new(0L, 0L), generations: [Generation::empty()] }
}

///|
pub fn KeyIndex::put(self : KeyIndex, main : Int64, sub : Int64) -> (Int64, Int64) {
  let rev = Revision::new(main, sub)
  let n = self.generations.length()
  let last_g = self.generations[n - 1]
  let g = if last_g.is_empty() {
    let ng : Generation = { ver: 1L, created: rev, revs: [rev] }
    self.generations[n - 1] = ng
    ng
  } else {
    last_g.ver = last_g.ver + 1L
    last_g.revs.push(rev)
    last_g
  }
  self.modified = rev
  (g.created.main, g.ver)
}

///|
pub fn KeyIndex::tombstone(self : KeyIndex, main : Int64, sub : Int64) -> Unit {
  let rev = Revision::new(main, sub)
  let n = self.generations.length()
  let last_g = self.generations[n - 1]
  if !last_g.is_empty() {
    last_g.ver = last_g.ver + 1L
    last_g.revs.push(rev)
    self.generations.push(Generation::empty())
    self.modified = rev
  }
}

///|
/// Compacts KeyIndex generations strictly older than `at_rev`, keeping the active revision <= at_rev.
pub fn KeyIndex::compact(self : KeyIndex, at_rev : Revision) -> Int {
  let mut pruned = 0
  let kept : Array[Generation] = []
  for i = 0; i < self.generations.length(); i = i + 1 {
    let g = self.generations[i]
    if g.is_empty() {
      kept.push(g)
      continue
    }
    let last_rev = g.revs[g.revs.length() - 1]
    if at_rev.ge(last_rev) && i < self.generations.length() - 1 {
      pruned = pruned + g.revs.length()
    } else {
      let trimmed : Array[Revision] = []
      let mut latest_before : Revision? = None
      for j = 0; j < g.revs.length(); j = j + 1 {
        let r = g.revs[j]
        if r.gt(at_rev) {
          trimmed.push(r)
        } else {
          latest_before = Some(r)
          pruned = pruned + 1
        }
      }
      let final_revs : Array[Revision] = []
      match latest_before {
        Some(lb) => {
          final_revs.push(lb)
          pruned = pruned - 1
        }
        None => ()
      }
      for j = 0; j < trimmed.length(); j = j + 1 {
        final_revs.push(trimmed[j])
      }
      if final_revs.length() > 0 {
        kept.push({ ver: g.ver, created: g.created, revs: final_revs })
      }
    }
  }
  self.generations.clear()
  for i = 0; i < kept.length(); i = i + 1 {
    self.generations.push(kept[i])
  }
  pruned
}

///|
pub struct MvccKeyValue {
  key : Bytes
  create_revision : Int64
  mod_revision : Int64
  version : Int64
  value : Bytes
  lease : Int64
}

///|
pub struct LeaseRecord {
  id : Int64
  ttl : Int64
  granted_ttl : Int64
  expiry_tick : Int64
  keys : Array[String]
}
