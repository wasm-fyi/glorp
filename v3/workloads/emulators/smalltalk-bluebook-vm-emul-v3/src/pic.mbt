/// Monomorphic & Polymorphic Inline Cache (PIC) + global megamorphic lookup cache
/// per Smalltalk message-send site.

pub enum PicState {
  Empty
  Mono(Int, CompiledMethod, StClass)
  Poly(Array[(Int, CompiledMethod, StClass)])
  Megamorphic
}

pub struct MegaEntry {
  mut class_id : Int
  mut selector : String
  mut meth : CompiledMethod?
  mut def_cls : StClass?
}

fn str_hash(s : String) -> Int {
  let mut h = 0x811C9DC5
  for i = 0; i < s.length(); i = i + 1 {
    h = h ^ s[i].to_int()
    h = h * 0x01000193
  }
  h
}

pub struct PicTable {
  slots : Array[PicState]
  mega_cache : Array[MegaEntry]
  mega_mask : Int
  mut mono_hits : Int
  mut poly_hits : Int
  mut mega_hits : Int
  mut cache_misses : Int
  mut dnu_count : Int
}

pub fn PicTable::new() -> PicTable {
  let cap = 512
  let mega_cache : Array[MegaEntry] = []
  for _i = 0; _i < cap; _i = _i + 1 {
    mega_cache.push({ class_id: -1, selector: "", meth: None, def_cls: None })
  }
  {
    slots: [],
    mega_cache,
    mega_mask: cap - 1,
    mono_hits: 0,
    poly_hits: 0,
    mega_hits: 0,
    cache_misses: 0,
    dnu_count: 0,
  }
}

pub fn PicTable::alloc_slot(self : PicTable) -> Int {
  let idx = self.slots.length()
  self.slots.push(Empty)
  idx
}

fn PicTable::mega_probe(
  self : PicTable,
  class_id : Int,
  selector : String,
) -> (CompiledMethod, StClass)? {
  let idx = ((class_id * 16777619) ^ str_hash(selector)) & self.mega_mask
  let e = self.mega_cache[idx]
  if e.class_id == class_id && e.selector == selector {
    match (e.meth, e.def_cls) {
      (Some(m), Some(dc)) => return Some((m, dc))
      _ => ()
    }
  }
  // Check second probe (2-way set associative) to reduce conflict misses.
  let idx2 = (idx + 1) & self.mega_mask
  let e2 = self.mega_cache[idx2]
  if e2.class_id == class_id && e2.selector == selector {
    match (e2.meth, e2.def_cls) {
      (Some(m), Some(dc)) => return Some((m, dc))
      _ => ()
    }
  }
  None
}

fn PicTable::mega_insert(
  self : PicTable,
  class_id : Int,
  selector : String,
  meth : CompiledMethod,
  def_cls : StClass,
) -> Unit {
  let idx = ((class_id * 16777619) ^ str_hash(selector)) & self.mega_mask
  let e = self.mega_cache[idx]
  if e.class_id == -1 || (e.class_id == class_id && e.selector == selector) {
    e.class_id = class_id
    e.selector = selector
    e.meth = Some(meth)
    e.def_cls = Some(def_cls)
    return
  }
  let idx2 = (idx + 1) & self.mega_mask
  let e2 = self.mega_cache[idx2]
  e2.class_id = class_id
  e2.selector = selector
  e2.meth = Some(meth)
  e2.def_cls = Some(def_cls)
}

/// Resolve a dynamic send `(recv_cls, selector)` through the site's inline cache:
/// Empty -> Mono -> Poly (up to 4 entries) -> Megamorphic global lookup cache.
pub fn PicTable::lookup(
  self : PicTable,
  pic_slot : Int,
  recv_cls : StClass,
  selector : String,
) -> (CompiledMethod, StClass)? {
  let cid = recv_cls.id
  match self.slots[pic_slot] {
    Mono(cached_id, cached_m, cached_dc) => {
      if cached_id == cid {
        self.mono_hits = self.mono_hits + 1
        return Some((cached_m, cached_dc))
      }
      self.cache_misses = self.cache_misses + 1
      match recv_cls.lookup_method(selector) {
        Some((m2, dc2)) => {
          let entries : Array[(Int, CompiledMethod, StClass)] = [
            (cached_id, cached_m, cached_dc),
            (cid, m2, dc2),
          ]
          self.slots[pic_slot] = Poly(entries)
          Some((m2, dc2))
        }
        None => {
          self.dnu_count = self.dnu_count + 1
          None
        }
      }
    }
    Poly(entries) => {
      for i = 0; i < entries.length(); i = i + 1 {
        let entry = entries[i]
        if entry.0 == cid {
          self.poly_hits = self.poly_hits + 1
          return Some((entry.1, entry.2))
        }
      }
      self.cache_misses = self.cache_misses + 1
      match recv_cls.lookup_method(selector) {
        Some((m2, dc2)) => {
          if entries.length() < 4 {
            entries.push((cid, m2, dc2))
          } else {
            // Exceeded 4-entry PIC capacity -> transition to Megamorphic and seed global cache
            self.slots[pic_slot] = Megamorphic
            for i = 0; i < entries.length(); i = i + 1 {
              let e = entries[i]
              self.mega_insert(e.0, selector, e.1, e.2)
            }
            self.mega_insert(cid, selector, m2, dc2)
          }
          Some((m2, dc2))
        }
        None => {
          self.dnu_count = self.dnu_count + 1
          None
        }
      }
    }
    Megamorphic => {
      match self.mega_probe(cid, selector) {
        Some(hit) => {
          self.mega_hits = self.mega_hits + 1
          Some(hit)
        }
        None => {
          self.cache_misses = self.cache_misses + 1
          match recv_cls.lookup_method(selector) {
            Some((m2, dc2)) => {
              self.mega_insert(cid, selector, m2, dc2)
              Some((m2, dc2))
            }
            None => {
              self.dnu_count = self.dnu_count + 1
              None
            }
          }
        }
      }
    }
    Empty => {
      self.cache_misses = self.cache_misses + 1
      match recv_cls.lookup_method(selector) {
        Some((m2, dc2)) => {
          self.slots[pic_slot] = Mono(cid, m2, dc2)
          Some((m2, dc2))
        }
        None => {
          self.dnu_count = self.dnu_count + 1
          None
        }
      }
    }
  }
}
