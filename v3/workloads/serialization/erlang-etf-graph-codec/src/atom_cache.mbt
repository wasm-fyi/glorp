///|
/// ERTS 2048-entry (8 segments x 256 internal slots) Atom Cache for Distribution Header (131, 68).
pub struct AtomCache {
  slots : Array[String?] // 2048 slots
  rev : @hashmap.HashMap[String, Int]
  mut next_alloc : Int
  mut hits : Int
  mut misses : Int
}

///|
pub fn AtomCache::new() -> AtomCache {
  {
    slots: Array::make(2048, None),
    rev: @hashmap.HashMap::new(),
    next_alloc: 0,
    hits: 0,
    misses: 0,
  }
}

///|
pub fn AtomCache::get_or_plan(
  self : AtomCache,
  atom : String,
  batch_atoms : Array[(Int, String, Bool)],
  batch_idx_map : @hashmap.HashMap[String, Int],
) -> Int {
  match batch_idx_map.get(atom) {
    Some(ref_idx) => {
      self.hits += 1
      ref_idx
    }
    None => {
      let ref_idx = batch_atoms.length()
      match self.rev.get(atom) {
        Some(global_slot) => {
          self.hits += 1
          batch_atoms.push((global_slot, atom, false))
        }
        None => {
          self.misses += 1
          let slot = self.next_alloc % 2048
          self.next_alloc += 1
          match self.slots[slot] {
            Some(old_atom) => self.rev.remove(old_atom)
            None => ()
          }
          self.slots[slot] = Some(atom)
          self.rev.set(atom, slot)
          batch_atoms.push((slot, atom, true))
        }
      }
      batch_idx_map.set(atom, ref_idx)
      ref_idx
    }
  }
}

///|
pub fn AtomCache::apply_slot(self : AtomCache, slot : Int, atom : String) -> Unit {
  if slot >= 0 && slot < 2048 {
    match self.slots[slot] {
      Some(old) => self.rev.remove(old)
      None => ()
    }
    self.slots[slot] = Some(atom)
    self.rev.set(atom, slot)
  }
}

///|
pub fn AtomCache::lookup_slot(self : AtomCache, slot : Int) -> String raise EtfError {
  if slot < 0 || slot >= 2048 {
    raise InvalidAtomCacheRef(slot)
  }
  match self.slots[slot] {
    Some(s) => s
    None => raise InvalidAtomCacheRef(slot)
  }
}
