// ============================================================================
// 64-bit Roaring Bitmap Operations over WasmGC ART Directory
// ============================================================================

priv struct Roaring64 {
  mut root : ArtNode?
}

fn Roaring64::new() -> Roaring64 {
  { root: None }
}

fn Roaring64::insert(self : Roaring64, val : UInt64) -> Unit {
  let key = hi48_bytes(val)
  let low16 = (val & 0xffffUL).to_int()
  self.root = Some(art_insert_val(self.root, key, 0, low16))
}

fn Roaring64::remove(self : Roaring64, val : UInt64) -> Unit {
  let key = hi48_bytes(val)
  let low16 = (val & 0xffffUL).to_int()
  self.root = art_remove_val(self.root, key, 0, low16)
}

fn Roaring64::contains(self : Roaring64, val : UInt64) -> Bool {
  let key = hi48_bytes(val)
  let low16 = (val & 0xffffUL).to_int()
  match art_lookup(self.root, key, 0) {
    None => false
    Some(c) => c.contains(low16)
  }
}

fn Roaring64::optimize(self : Roaring64) -> Unit {
  self.root = art_optimize(self.root)
}

fn Roaring64::cardinality(self : Roaring64) -> UInt64 {
  let entries : Array[(Bytes, Container)] = []
  art_collect(self.root, entries)
  let mut total = 0UL
  for i = 0; i < entries.length(); i = i + 1 {
    let (_, c) = entries[i]
    total = total + c.cardinality().to_uint64()
  }
  total
}

fn Roaring64::rank64(self : Roaring64, val : UInt64) -> UInt64 {
  let hi = val >> 16
  let low16 = (val & 0xffffUL).to_int()
  let entries : Array[(Bytes, Container)] = []
  art_collect(self.root, entries)
  let mut total = 0UL
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, c) = entries[i]
    let khi = bytes_to_hi48(k)
    if khi < hi {
      total = total + c.cardinality().to_uint64()
    } else if khi == hi {
      total = total + c.rank16(low16).to_uint64()
      break
    } else {
      break
    }
  }
  total
}

fn Roaring64::select64(self : Roaring64, k : UInt64) -> UInt64? {
  let entries : Array[(Bytes, Container)] = []
  art_collect(self.root, entries)
  let mut rem = k
  for i = 0; i < entries.length(); i = i + 1 {
    let (key, c) = entries[i]
    let card = c.cardinality().to_uint64()
    if rem < card {
      let low = c.select16(rem.to_int()).to_uint64()
      return Some((bytes_to_hi48(key) << 16) | low)
    }
    rem = rem - card
  }
  None
}

fn Roaring64::union(self : Roaring64, other : Roaring64) -> Roaring64 {
  let ea : Array[(Bytes, Container)] = []
  let eb : Array[(Bytes, Container)] = []
  art_collect(self.root, ea)
  art_collect(other.root, eb)
  let out = Roaring64::new()
  let mut i = 0
  let mut j = 0
  while i < ea.length() && j < eb.length() {
    let (ka, ca) = ea[i]
    let (kb, cb) = eb[j]
    let ha = bytes_to_hi48(ka)
    let hb = bytes_to_hi48(kb)
    if ha < hb {
      out.root = Some(art_insert_container(out.root, ka, 0, ca.copy_c()))
      i = i + 1
    } else if hb < ha {
      out.root = Some(art_insert_container(out.root, kb, 0, cb.copy_c()))
      j = j + 1
    } else {
      out.root = Some(art_insert_container(out.root, ka, 0, container_union(ca, cb)))
      i = i + 1
      j = j + 1
    }
  }
  while i < ea.length() {
    let (ka, ca) = ea[i]
    out.root = Some(art_insert_container(out.root, ka, 0, ca.copy_c()))
    i = i + 1
  }
  while j < eb.length() {
    let (kb, cb) = eb[j]
    out.root = Some(art_insert_container(out.root, kb, 0, cb.copy_c()))
    j = j + 1
  }
  out
}

fn Roaring64::intersect(self : Roaring64, other : Roaring64) -> Roaring64 {
  let ea : Array[(Bytes, Container)] = []
  let eb : Array[(Bytes, Container)] = []
  art_collect(self.root, ea)
  art_collect(other.root, eb)
  let out = Roaring64::new()
  let mut i = 0
  let mut j = 0
  while i < ea.length() && j < eb.length() {
    let (ka, ca) = ea[i]
    let (kb, cb) = eb[j]
    let ha = bytes_to_hi48(ka)
    let hb = bytes_to_hi48(kb)
    if ha < hb {
      i = i + 1
    } else if hb < ha {
      j = j + 1
    } else {
      let inter = container_intersect(ca, cb)
      if !inter.is_empty() {
        out.root = Some(art_insert_container(out.root, ka, 0, inter))
      }
      i = i + 1
      j = j + 1
    }
  }
  out
}

fn Roaring64::difference(self : Roaring64, other : Roaring64) -> Roaring64 {
  let ea : Array[(Bytes, Container)] = []
  let eb : Array[(Bytes, Container)] = []
  art_collect(self.root, ea)
  art_collect(other.root, eb)
  let out = Roaring64::new()
  let mut i = 0
  let mut j = 0
  while i < ea.length() && j < eb.length() {
    let (ka, ca) = ea[i]
    let (kb, cb) = eb[j]
    let ha = bytes_to_hi48(ka)
    let hb = bytes_to_hi48(kb)
    if ha < hb {
      out.root = Some(art_insert_container(out.root, ka, 0, ca.copy_c()))
      i = i + 1
    } else if hb < ha {
      j = j + 1
    } else {
      let d = container_diff(ca, cb)
      if !d.is_empty() {
        out.root = Some(art_insert_container(out.root, ka, 0, d))
      }
      i = i + 1
      j = j + 1
    }
  }
  while i < ea.length() {
    let (ka, ca) = ea[i]
    out.root = Some(art_insert_container(out.root, ka, 0, ca.copy_c()))
    i = i + 1
  }
  out
}
