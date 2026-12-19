///|
pub struct Dot {
  replica : Int
  seq : Int
} derive(Eq, Compare)

///|
pub struct DotContext {
  mut vv : @sorted_map.SortedMap[Int, Int]
  mut cloud : Array[Dot]
}

///|
pub fn DotContext::new() -> DotContext {
  { vv: @sorted_map.new(), cloud: [] }
}

///|
pub fn DotContext::clone(self : DotContext) -> DotContext {
  let c : Array[Dot] = []
  for i = 0; i < self.cloud.length(); i = i + 1 {
    c.push(self.cloud[i])
  }
  { vv: self.vv, cloud: c }
}

///|
pub fn DotContext::contains(self : DotContext, dot : Dot) -> Bool {
  match self.vv.get(dot.replica) {
    Some(max_seq) => if dot.seq <= max_seq { return true }
    None => ()
  }
  for i = 0; i < self.cloud.length(); i = i + 1 {
    if self.cloud[i] == dot {
      return true
    }
  }
  false
}

///|
pub fn DotContext::next_dot(self : DotContext, replica : Int) -> Dot {
  let cur = match self.vv.get(replica) {
    Some(v) => v
    None => 0
  }
  let next_seq = cur + 1
  self.vv = self.vv.add(replica, next_seq)
  { replica, seq: next_seq }
}

///|
pub fn DotContext::compact(self : DotContext) -> Unit {
  if self.cloud.is_empty() {
    return
  }
  self.cloud.sort()
  let remaining : Array[Dot] = []
  let mut prev_valid = false
  let mut prev_dot : Dot = { replica: 0, seq: 0 }
  for i = 0; i < self.cloud.length(); i = i + 1 {
    let d = self.cloud[i]
    if prev_valid && d == prev_dot {
      continue
    }
    prev_valid = true
    prev_dot = d
    let cur = match self.vv.get(d.replica) {
      Some(v) => v
      None => 0
    }
    if d.seq <= cur {
      continue
    } else if d.seq == cur + 1 {
      self.vv = self.vv.add(d.replica, d.seq)
    } else {
      remaining.push(d)
    }
  }
  self.cloud = remaining
}

///|
pub fn DotContext::add_dot(self : DotContext, dot : Dot) -> Unit {
  let cur = match self.vv.get(dot.replica) {
    Some(v) => v
    None => 0
  }
  if dot.seq <= cur {
    return
  }
  if dot.seq == cur + 1 {
    self.vv = self.vv.add(dot.replica, dot.seq)
    self.compact()
  } else {
    self.cloud.push(dot)
    self.compact()
  }
}

///|
pub fn DotContext::join(a : DotContext, b : DotContext) -> DotContext {
  let mut merged_vv = a.vv
  b.vv.each(fn(rep, seq_b) {
    let seq_a = match merged_vv.get(rep) {
      Some(v) => v
      None => 0
    }
    if seq_b > seq_a {
      merged_vv = merged_vv.add(rep, seq_b)
    }
  })
  let merged_cloud : Array[Dot] = []
  for i = 0; i < a.cloud.length(); i = i + 1 {
    merged_cloud.push(a.cloud[i])
  }
  for i = 0; i < b.cloud.length(); i = i + 1 {
    merged_cloud.push(b.cloud[i])
  }
  let res : DotContext = { vv: merged_vv, cloud: merged_cloud }
  res.compact()
  res
}

///|
pub fn DotContext::equals(self : DotContext, other : DotContext) -> Bool {
  if self.vv.length() != other.vv.length() {
    return false
  }
  if self.cloud.length() != other.cloud.length() {
    return false
  }
  let mut same = true
  self.vv.each(fn(rep, s) {
    match other.vv.get(rep) {
      Some(os) => if os != s { same = false }
      None => same = false
    }
  })
  if not(same) {
    return false
  }
  for i = 0; i < self.cloud.length(); i = i + 1 {
    if self.cloud[i] != other.cloud[i] {
      return false
    }
  }
  true
}

///|
pub fn DotContext::encode(self : DotContext, buf : @buffer.Buffer) -> Unit {
  buf.write_int_le(self.vv.length())
  self.vv.each(fn(rep, seq) {
    buf.write_int_le(rep)
    buf.write_int_le(seq)
  })
  buf.write_int_le(self.cloud.length())
  for i = 0; i < self.cloud.length(); i = i + 1 {
    buf.write_int_le(self.cloud[i].replica)
    buf.write_int_le(self.cloud[i].seq)
  }
}
