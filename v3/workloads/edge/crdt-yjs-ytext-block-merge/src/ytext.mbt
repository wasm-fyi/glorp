#derive(Eq, Hash)
pub struct YId {
  client : Int
  clock : Int
}

pub struct YOp {
  id : YId
  origin_left : YId?
  origin_right : YId?
  content : String
  is_delete : Bool
  del_target : YId
  del_len : Int
}

pub struct Item {
  id : YId
  mut len : Int
  origin_left : YId?
  origin_right : YId?
  mut left : Item?
  mut right : Item?
  mut content : String
  mut deleted : Bool
}

pub struct YDoc {
  client_id : Int
  mut head : Item?
  mut tail : Item?
  store : @hashmap.HashMap[Int, Array[Item]]
  sv : @hashmap.HashMap[Int, Int]
  pending_inserts : Array[YOp]
  pending_deletes : Array[(YId, Int)]
  mut split_count : Int
  mut conflict_count : Int
}

pub fn YDoc::new(client_id : Int) -> YDoc {
  {
    client_id,
    head: None,
    tail: None,
    store: @hashmap.HashMap([], capacity=8),
    sv: @hashmap.HashMap([], capacity=8),
    pending_inserts: [],
    pending_deletes: [],
    split_count: 0,
    conflict_count: 0,
  }
}

pub fn YDoc::get_clock(self : YDoc, client : Int) -> Int {
  match self.sv.get(client) {
    Some(c) => c
    None => 0
  }
}

fn substr(s : String, start : Int, len : Int) -> String {
  let buf = StringBuilder(capacity=len)
  for i = 0; i < len; i = i + 1 {
    buf.write_char(s.get_char(start + i).unwrap())
  }
  buf.to_string()
}

fn YDoc::store_push(self : YDoc, item : Item) -> Unit {
  match self.store.get(item.id.client) {
    Some(arr) => arr.push(item)
    None => self.store.set(item.id.client, [item])
  }
}

fn YDoc::store_insert_after(self : YDoc, target : Item, new_item : Item) -> Unit {
  match self.store.get(target.id.client) {
    Some(arr) => {
      let mut idx = -1
      for i = 0; i < arr.length(); i = i + 1 {
        if arr[i].id == target.id {
          idx = i
          break
        }
      }
      if idx >= 0 {
        arr.insert(idx + 1, new_item)
      } else {
        arr.push(new_item)
      }
    }
    None => self.store.set(target.id.client, [new_item])
  }
}

fn YDoc::find_item_index_in_store(self : YDoc, id : YId) -> (Array[Item]?, Int) {
  match self.store.get(id.client) {
    None => (None, -1)
    Some(arr) => {
      let mut lo = 0
      let mut hi = arr.length() - 1
      while lo <= hi {
        let mid = (lo + hi) / 2
        let it = arr[mid]
        if id.clock < it.id.clock {
          hi = mid - 1
        } else if id.clock >= it.id.clock + it.len {
          lo = mid + 1
        } else {
          return (Some(arr), mid)
        }
      }
      (Some(arr), -1)
    }
  }
}

// Split WasmGC Item struct at `offset` (0 < offset < item.len)
pub fn YDoc::split_item(self : YDoc, item : Item, offset : Int) -> Item {
  if offset <= 0 || offset >= item.len {
    return item
  }
  self.split_count = self.split_count + 1
  let left_str = substr(item.content, 0, offset)
  let right_str = substr(item.content, offset, item.len - offset)
  let right_id : YId = { client: item.id.client, clock: item.id.clock + offset }
  let right_origin_left : YId = {
    client: item.id.client,
    clock: item.id.clock + offset - 1,
  }
  let right_item : Item = {
    id: right_id,
    len: item.len - offset,
    origin_left: Some(right_origin_left),
    origin_right: item.origin_right,
    left: Some(item),
    right: item.right,
    content: right_str,
    deleted: item.deleted,
  }
  match item.right {
    Some(r) => r.left = Some(right_item)
    None => self.tail = Some(right_item)
  }
  item.right = Some(right_item)
  item.len = offset
  item.content = left_str
  self.store_insert_after(item, right_item)
  right_item
}

// Get Item starting at exact `id` (splitting if needed), or None if not yet present
fn YDoc::get_item_start(self : YDoc, id : YId) -> Item? {
  let (arr_opt, idx) = self.find_item_index_in_store(id)
  match arr_opt {
    None => None
    Some(arr) => {
      if idx < 0 {
        return None
      }
      let it = arr[idx]
      let off = id.clock - it.id.clock
      if off > 0 {
        Some(self.split_item(it, off))
      } else {
        Some(it)
      }
    }
  }
}

// Get Item ending at exact `id` (splitting after `id` if needed), or None if not yet present
fn YDoc::get_item_end(self : YDoc, id : YId) -> Item? {
  let (arr_opt, idx) = self.find_item_index_in_store(id)
  match arr_opt {
    None => None
    Some(arr) => {
      if idx < 0 {
        return None
      }
      let it = arr[idx]
      let off = id.clock - it.id.clock
      if off + 1 < it.len {
        let _ = self.split_item(it, off + 1)
      }
      Some(it)
    }
  }
}

fn same_item(a : Item?, b : Item?) -> Bool {
  match (a, b) {
    (None, None) => true
    (Some(x), Some(y)) => x.id == y.id
    _ => false
  }
}

// True if `a` appears strictly before `b` in the current linked list (None = left sentinel)
fn YDoc::is_before(self : YDoc, a : Item?, b : Item?) -> Bool {
  if same_item(a, b) {
    return false
  }
  match a {
    None => true
    Some(ai) =>
      match b {
        None => false
        Some(bi) => {
          let mut cur = self.head
          while true {
            match cur {
              None => return false
              Some(c) => {
                if c.id == ai.id {
                  return true
                }
                if c.id == bi.id {
                  return false
                }
                cur = c.right
              }
            }
          }
          false
        }
      }
  }
}

fn YDoc::link_between(self : YDoc, item : Item, left_nb : Item?) -> Unit {
  item.left = left_nb
  match left_nb {
    None => {
      item.right = self.head
      match self.head {
        Some(h) => h.left = Some(item)
        None => self.tail = Some(item)
      }
      self.head = Some(item)
    }
    Some(ln) => {
      item.right = ln.right
      match ln.right {
        Some(rn) => rn.left = Some(item)
        None => self.tail = Some(item)
      }
      ln.right = Some(item)
    }
  }
}

fn YDoc::try_integrate_op(self : YDoc, op : YOp) -> Bool {
  // Check idempotency: skip if already integrated
  let existing = self.get_clock(op.id.client)
  if op.id.clock < existing {
    return true
  }
  // Ensure causal clock order for this client
  if op.id.clock > existing {
    return false
  }

  let left_nb : Item? = match op.origin_left {
    None => None
    Some(ol) =>
      match self.get_item_end(ol) {
        None => return false
        Some(it) => Some(it)
      }
  }

  let right_nb : Item? = match op.origin_right {
    None => None
    Some(or_id) =>
      match self.get_item_start(or_id) {
        None => return false
        Some(it) => Some(it)
      }
  }

  // YATA conflict resolution scan between left_nb and right_nb
  let mut scanning = match left_nb {
    None => self.head
    Some(ln) => ln.right
  }
  let mut insert_after = left_nb
  let conflicting : Array[Item] = []

  while !same_item(scanning, right_nb) {
    match scanning {
      None => break
      Some(o) => {
        self.conflict_count = self.conflict_count + 1
        conflicting.push(o)

        let o_origin_left : Item? = match o.origin_left {
          None => None
          Some(ool) => self.get_item_end(ool)
        }
        let o_origin_right : Item? = match o.origin_right {
          None => None
          Some(oor) => self.get_item_start(oor)
        }

        if same_item(o_origin_left, left_nb) {
          if o.id.client < op.id.client {
            insert_after = Some(o)
            conflicting.clear()
          } else if same_item(o_origin_right, right_nb) {
            break
          }
        } else if self.is_before(left_nb, o_origin_left) {
          // Check if o.origin_left is already in conflicting items before o
          let mut found_in_conf = false
          match o_origin_left {
            Some(ool_it) =>
              for k = 0; k < conflicting.length(); k = k + 1 {
                if conflicting[k].id == ool_it.id {
                  found_in_conf = true
                  break
                }
              }
            None => ()
          }
          if !found_in_conf {
            break
          }
        } else {
          // o.origin_left is strictly to the left of our origin_left
          break
        }
        scanning = o.right
      }
    }
  }

  let new_item : Item = {
    id: op.id,
    len: op.content.length(),
    origin_left: op.origin_left,
    origin_right: op.origin_right,
    left: None,
    right: None,
    content: op.content,
    deleted: false,
  }
  self.link_between(new_item, insert_after)
  self.store_push(new_item)
  self.sv.set(op.id.client, op.id.clock + new_item.len)
  true
}

fn YDoc::try_apply_delete(self : YDoc, target : YId, del_len : Int) -> Bool {
  let mut remaining = del_len
  let mut cur_clock = target.clock
  while remaining > 0 {
    match self.get_item_start({ client: target.client, clock: cur_clock }) {
      None => return false
      Some(it) => {
        if remaining < it.len {
          let _ = self.split_item(it, remaining)
        }
        it.deleted = true
        cur_clock = cur_clock + it.len
        remaining = remaining - it.len
      }
    }
  }
  true
}

fn YDoc::flush_pending(self : YDoc) -> Unit {
  let mut progressed = true
  while progressed {
    progressed = false
    let next_ins : Array[YOp] = []
    for i = 0; i < self.pending_inserts.length(); i = i + 1 {
      let op = self.pending_inserts[i]
      if self.try_integrate_op(op) {
        progressed = true
      } else {
        next_ins.push(op)
      }
    }
    self.pending_inserts.clear()
    for i = 0; i < next_ins.length(); i = i + 1 {
      self.pending_inserts.push(next_ins[i])
    }

    let next_del : Array[(YId, Int)] = []
    for i = 0; i < self.pending_deletes.length(); i = i + 1 {
      let (tid, tlen) = self.pending_deletes[i]
      if self.try_apply_delete(tid, tlen) {
        progressed = true
      } else {
        next_del.push((tid, tlen))
      }
    }
    self.pending_deletes.clear()
    for i = 0; i < next_del.length(); i = i + 1 {
      self.pending_deletes.push(next_del[i])
    }
  }
}

pub fn YDoc::apply_remote(self : YDoc, op : YOp) -> Unit {
  if op.is_delete {
    if !self.try_apply_delete(op.del_target, op.del_len) {
      self.pending_deletes.push((op.del_target, op.del_len))
    }
  } else {
    if !self.try_integrate_op(op) {
      self.pending_inserts.push(op)
    }
  }
  self.flush_pending()
}

pub fn YDoc::local_insert(self : YDoc, pos : Int, text : String) -> YOp {
  let mut remaining = pos
  let mut left_nb : Item? = None
  let mut right_nb : Item? = self.head

  while true {
    match right_nb {
      None => break
      Some(it) => {
        if !it.deleted {
          if remaining == 0 {
            break
          }
          if remaining < it.len {
            let split_r = self.split_item(it, remaining)
            left_nb = Some(it)
            right_nb = Some(split_r)
            break
          }
          remaining = remaining - it.len
        }
        left_nb = Some(it)
        right_nb = it.right
      }
    }
  }

  let clock = self.get_clock(self.client_id)
  let ol : YId? = match left_nb {
    None => None
    Some(ln) => Some({ client: ln.id.client, clock: ln.id.clock + ln.len - 1 })
  }
  let or_id : YId? = match right_nb {
    None => None
    Some(rn) => Some(rn.id)
  }
  let op : YOp = {
    id: { client: self.client_id, clock },
    origin_left: ol,
    origin_right: or_id,
    content: text,
    is_delete: false,
    del_target: { client: 0, clock: 0 },
    del_len: 0,
  }
  let _ = self.try_integrate_op(op)
  op
}

pub fn YDoc::local_delete(self : YDoc, pos : Int, count : Int) -> Array[YOp] {
  let ops : Array[YOp] = []
  let mut remaining_skip = pos
  let mut remaining_del = count
  let mut cur = self.head

  while remaining_del > 0 {
    match cur {
      None => break
      Some(it) => {
        if !it.deleted {
          if remaining_skip >= it.len {
            remaining_skip = remaining_skip - it.len
          } else {
            let mut target_it = it
            if remaining_skip > 0 {
              target_it = self.split_item(it, remaining_skip)
              remaining_skip = 0
            }
            if remaining_del < target_it.len {
              let _ = self.split_item(target_it, remaining_del)
            }
            target_it.deleted = true
            remaining_del = remaining_del - target_it.len
            ops.push({
              id: { client: self.client_id, clock: -1 },
              origin_left: None,
              origin_right: None,
              content: "",
              is_delete: true,
              del_target: target_it.id,
              del_len: target_it.len,
            })
            cur = target_it.right
            continue
          }
        }
        cur = it.right
      }
    }
  }
  ops
}

pub fn YDoc::live_len(self : YDoc) -> Int {
  let mut total = 0
  let mut cur = self.head
  while true {
    match cur {
      None => break
      Some(it) => {
        if !it.deleted {
          total = total + it.len
        }
        cur = it.right
      }
    }
  }
  total
}

pub fn YDoc::to_string(self : YDoc) -> String {
  let buf = StringBuilder(capacity=256)
  let mut cur = self.head
  while true {
    match cur {
      None => break
      Some(it) => {
        if !it.deleted {
          buf.write_string(it.content)
        }
        cur = it.right
      }
    }
  }
  buf.to_string()
}

pub fn YDoc::block_stats(self : YDoc) -> (Int, Int) {
  let mut blocks = 0
  let mut tombstones = 0
  let mut cur = self.head
  while true {
    match cur {
      None => break
      Some(it) => {
        blocks = blocks + 1
        if it.deleted {
          tombstones = tombstones + 1
        }
        cur = it.right
      }
    }
  }
  (blocks, tombstones)
}
