// ============================================================================
// Adaptive Radix Tree (ART-4 / ART-16 / ART-48 / ART-256) for 48-bit Prefixes
// ============================================================================

fn hi48_bytes(val : UInt64) -> Bytes {
  let hi = val >> 16
  let arr : FixedArray[Byte] = [
    ((hi >> 40) & 0xffUL).to_byte(),
    ((hi >> 32) & 0xffUL).to_byte(),
    ((hi >> 24) & 0xffUL).to_byte(),
    ((hi >> 16) & 0xffUL).to_byte(),
    ((hi >> 8) & 0xffUL).to_byte(),
    (hi & 0xffUL).to_byte(),
  ]
  Bytes::from_array(arr)
}

fn bytes_to_hi48(b : Bytes) -> UInt64 {
  let mut acc = 0UL
  for i = 0; i < 6; i = i + 1 {
    acc = (acc << 8) | b[i].to_int().to_uint64()
  }
  acc
}

priv struct ArtInner {
  mut prefix : Array[Byte]
  mut kind : Int // 4, 16, 48, 256
  mut keys : Array[Byte]
  mut children : Array[ArtNode?]
  mut count : Int
}

priv enum ArtNode {
  Leaf(Bytes, Container)
  Inner(ArtInner)
}

fn ArtInner::new4(prefix : Array[Byte]) -> ArtInner {
  {
    prefix,
    kind: 4,
    keys: [],
    children: [],
    count: 0,
  }
}

fn ArtInner::find_child(self : ArtInner, b : Byte) -> ArtNode? {
  if self.kind == 4 || self.kind == 16 {
    for i = 0; i < self.keys.length(); i = i + 1 {
      if self.keys[i] == b {
        return self.children[i]
      }
    }
    None
  } else if self.kind == 48 {
    let idx = self.keys[b.to_int()].to_int()
    if idx == 255 {
      None
    } else {
      self.children[idx]
    }
  } else {
    self.children[b.to_int()]
  }
}

fn ArtInner::replace_child(self : ArtInner, b : Byte, node : ArtNode) -> Unit {
  if self.kind == 4 || self.kind == 16 {
    for i = 0; i < self.keys.length(); i = i + 1 {
      if self.keys[i] == b {
        self.children[i] = Some(node)
        return
      }
    }
  } else if self.kind == 48 {
    let idx = self.keys[b.to_int()].to_int()
    if idx != 255 {
      self.children[idx] = Some(node)
    }
  } else {
    self.children[b.to_int()] = Some(node)
  }
}

fn ArtInner::grow(self : ArtInner) -> Unit {
  if self.kind == 4 {
    self.kind = 16
  } else if self.kind == 16 {
    let map : Array[Byte] = Array::make(256, b'\xff')
    let new_ch : Array[ArtNode?] = Array::make(48, None)
    for i = 0; i < self.keys.length(); i = i + 1 {
      map[self.keys[i].to_int()] = i.to_byte()
      new_ch[i] = self.children[i]
    }
    self.kind = 48
    self.keys = map
    self.children = new_ch
  } else if self.kind == 48 {
    let new_ch : Array[ArtNode?] = Array::make(256, None)
    for b = 0; b < 256; b = b + 1 {
      let idx = self.keys[b].to_int()
      if idx != 255 {
        new_ch[b] = self.children[idx]
      }
    }
    self.kind = 256
    self.keys = []
    self.children = new_ch
  }
}

fn ArtInner::add_child(self : ArtInner, b : Byte, node : ArtNode) -> Unit {
  if (self.kind == 4 && self.count >= 4) ||
     (self.kind == 16 && self.count >= 16) ||
     (self.kind == 48 && self.count >= 48) {
    self.grow()
  }
  if self.kind == 4 || self.kind == 16 {
    // Keep keys sorted
    let mut pos = 0
    while pos < self.keys.length() && self.keys[pos] < b {
      pos = pos + 1
    }
    self.keys.insert(pos, b)
    self.children.insert(pos, Some(node))
    self.count = self.count + 1
  } else if self.kind == 48 {
    let mut slot = -1
    for i = 0; i < 48; i = i + 1 {
      match self.children[i] {
        None => {
          slot = i
          break
        }
        Some(_) => ()
      }
    }
    self.keys[b.to_int()] = slot.to_byte()
    self.children[slot] = Some(node)
    self.count = self.count + 1
  } else {
    self.children[b.to_int()] = Some(node)
    self.count = self.count + 1
  }
}

fn art_lookup(node_opt : ArtNode?, key : Bytes, depth : Int) -> Container? {
  match node_opt {
    None => None
    Some(Leaf(k, c)) => {
      for i = depth; i < 6; i = i + 1 {
        if k[i] != key[i] {
          return None
        }
      }
      Some(c)
    }
    Some(Inner(inn)) => {
      let plen = inn.prefix.length()
      for i = 0; i < plen; i = i + 1 {
        if inn.prefix[i] != key[depth + i] {
          return None
        }
      }
      let next_d = depth + plen
      art_lookup(inn.find_child(key[next_d]), key, next_d + 1)
    }
  }
}

fn art_insert_val(node_opt : ArtNode?, key : Bytes, depth : Int, low16 : Int) -> ArtNode {
  match node_opt {
    None => Leaf(key, ArrayC([low16]))
    Some(Leaf(ek, ec)) => {
      let mut lcp = 0
      while depth + lcp < 6 && ek[depth + lcp] == key[depth + lcp] {
        lcp = lcp + 1
      }
      if depth + lcp == 6 {
        Leaf(ek, ec.insert(low16))
      } else {
        let pfx : Array[Byte] = []
        for i = 0; i < lcp; i = i + 1 {
          pfx.push(key[depth + i])
        }
        let inn = ArtInner::new4(pfx)
        let split_d = depth + lcp
        inn.add_child(ek[split_d], Leaf(ek, ec))
        inn.add_child(key[split_d], Leaf(key, ArrayC([low16])))
        Inner(inn)
      }
    }
    Some(Inner(inn)) => {
      let plen = inn.prefix.length()
      let mut mismatch = -1
      for i = 0; i < plen; i = i + 1 {
        if inn.prefix[i] != key[depth + i] {
          mismatch = i
          break
        }
      }
      if mismatch >= 0 {
        let common : Array[Byte] = []
        for i = 0; i < mismatch; i = i + 1 {
          common.push(inn.prefix[i])
        }
        let old_b = inn.prefix[mismatch]
        let new_pfx : Array[Byte] = []
        for i = mismatch + 1; i < plen; i = i + 1 {
          new_pfx.push(inn.prefix[i])
        }
        inn.prefix = new_pfx

        let parent = ArtInner::new4(common)
        parent.add_child(old_b, Inner(inn))
        parent.add_child(key[depth + mismatch], Leaf(key, ArrayC([low16])))
        Inner(parent)
      } else {
        let next_d = depth + plen
        let b = key[next_d]
        match inn.find_child(b) {
          None => {
            inn.add_child(b, Leaf(key, ArrayC([low16])))
            Inner(inn)
          }
          Some(ch) => {
            let updated = art_insert_val(Some(ch), key, next_d + 1, low16)
            inn.replace_child(b, updated)
            Inner(inn)
          }
        }
      }
    }
  }
}

fn art_insert_container(node_opt : ArtNode?, key : Bytes, depth : Int, c : Container) -> ArtNode {
  if c.is_empty() {
    match node_opt {
      Some(n) => return n
      None => return Leaf(key, c)
    }
  }
  match node_opt {
    None => Leaf(key, c)
    Some(Leaf(ek, ec)) => {
      let mut lcp = 0
      while depth + lcp < 6 && ek[depth + lcp] == key[depth + lcp] {
        lcp = lcp + 1
      }
      if depth + lcp == 6 {
        Leaf(ek, container_union(ec, c))
      } else {
        let pfx : Array[Byte] = []
        for i = 0; i < lcp; i = i + 1 {
          pfx.push(key[depth + i])
        }
        let inn = ArtInner::new4(pfx)
        let split_d = depth + lcp
        inn.add_child(ek[split_d], Leaf(ek, ec))
        inn.add_child(key[split_d], Leaf(key, c))
        Inner(inn)
      }
    }
    Some(Inner(inn)) => {
      let plen = inn.prefix.length()
      let mut mismatch = -1
      for i = 0; i < plen; i = i + 1 {
        if inn.prefix[i] != key[depth + i] {
          mismatch = i
          break
        }
      }
      if mismatch >= 0 {
        let common : Array[Byte] = []
        for i = 0; i < mismatch; i = i + 1 {
          common.push(inn.prefix[i])
        }
        let old_b = inn.prefix[mismatch]
        let new_pfx : Array[Byte] = []
        for i = mismatch + 1; i < plen; i = i + 1 {
          new_pfx.push(inn.prefix[i])
        }
        inn.prefix = new_pfx

        let parent = ArtInner::new4(common)
        parent.add_child(old_b, Inner(inn))
        parent.add_child(key[depth + mismatch], Leaf(key, c))
        Inner(parent)
      } else {
        let next_d = depth + plen
        let b = key[next_d]
        match inn.find_child(b) {
          None => {
            inn.add_child(b, Leaf(key, c))
            Inner(inn)
          }
          Some(ch) => {
            let updated = art_insert_container(Some(ch), key, next_d + 1, c)
            inn.replace_child(b, updated)
            Inner(inn)
          }
        }
      }
    }
  }
}

fn art_remove_val(node_opt : ArtNode?, key : Bytes, depth : Int, low16 : Int) -> ArtNode? {
  match node_opt {
    None => None
    Some(Leaf(ek, ec)) => {
      for i = depth; i < 6; i = i + 1 {
        if ek[i] != key[i] {
          return Some(Leaf(ek, ec))
        }
      }
      let next_c = ec.remove(low16)
      if next_c.is_empty() {
        None
      } else {
        Some(Leaf(ek, next_c))
      }
    }
    Some(Inner(inn)) => {
      let plen = inn.prefix.length()
      for i = 0; i < plen; i = i + 1 {
        if inn.prefix[i] != key[depth + i] {
          return Some(Inner(inn))
        }
      }
      let next_d = depth + plen
      let b = key[next_d]
      match inn.find_child(b) {
        None => Some(Inner(inn))
        Some(ch) => {
          match art_remove_val(Some(ch), key, next_d + 1, low16) {
            Some(updated) => inn.replace_child(b, updated)
            None => ()
          }
          Some(Inner(inn))
        }
      }
    }
  }
}

fn art_collect(node_opt : ArtNode?, out : Array[(Bytes, Container)]) -> Unit {
  match node_opt {
    None => ()
    Some(Leaf(k, c)) => {
      if !c.is_empty() {
        out.push((k, c))
      }
    }
    Some(Inner(inn)) => {
      if inn.kind == 4 || inn.kind == 16 {
        for i = 0; i < inn.children.length(); i = i + 1 {
          art_collect(inn.children[i], out)
        }
      } else if inn.kind == 48 {
        for b = 0; b < 256; b = b + 1 {
          let idx = inn.keys[b].to_int()
          if idx != 255 {
            art_collect(inn.children[idx], out)
          }
        }
      } else {
        for b = 0; b < 256; b = b + 1 {
          art_collect(inn.children[b], out)
        }
      }
    }
  }
}

fn art_optimize(node_opt : ArtNode?) -> ArtNode? {
  match node_opt {
    None => None
    Some(Leaf(k, c)) => {
      let opt = c.optimize()
      if opt.is_empty() {
        None
      } else {
        Some(Leaf(k, opt))
      }
    }
    Some(Inner(inn)) => {
      for i = 0; i < inn.children.length(); i = i + 1 {
        inn.children[i] = art_optimize(inn.children[i])
      }
      Some(Inner(inn))
    }
  }
}
