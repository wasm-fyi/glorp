pub struct Partition {
  n : Int
  lab : Array[Int]
  inv : Array[Int]
  cell_of : Array[Int]
  cell_start : Array[Int]
  cell_len : Array[Int]
  mut num_cells : Int
  active : @deque.Deque[Int]
  in_active : Array[Bool]
}

pub fn Partition::new_unit(n : Int) -> Partition {
  let lab = Array::makei(n, fn(i) { i })
  let inv = Array::makei(n, fn(i) { i })
  let cell_of = Array::make(n, 0)
  let cell_start = Array::make(n, 0)
  let cell_len = Array::make(n, 0)
  cell_start[0] = 0
  cell_len[0] = n
  let active : @deque.Deque[Int] = @deque.new()
  let in_active = Array::make(n, false)
  if n > 0 {
    active.push_back(0)
    in_active[0] = true
  }
  {
    n,
    lab,
    inv,
    cell_of,
    cell_start,
    cell_len,
    num_cells: if n > 0 { 1 } else { 0 },
    active,
    in_active,
  }
}

pub fn Partition::clone(self : Partition) -> Partition {
  let lab = self.lab.copy()
  let inv = self.inv.copy()
  let cell_of = self.cell_of.copy()
  let cell_start = self.cell_start.copy()
  let cell_len = self.cell_len.copy()
  let active : @deque.Deque[Int] = @deque.new()
  let in_active = Array::make(self.n, false)
  {
    n: self.n,
    lab,
    inv,
    cell_of,
    cell_start,
    cell_len,
    num_cells: self.num_cells,
    active,
    in_active,
  }
}

pub fn Partition::individualize(self : Partition, v : Int) -> Unit {
  let cid = self.cell_of[v]
  let s = self.cell_start[cid]
  let len = self.cell_len[cid]
  if len <= 1 {
    return
  }
  let pos = self.inv[v]
  if pos != s {
    let other = self.lab[s]
    self.lab[s] = v
    self.lab[pos] = other
    self.inv[v] = s
    self.inv[other] = pos
  }
  let new_cid = self.num_cells
  self.num_cells += 1
  self.cell_of[v] = new_cid
  self.cell_start[new_cid] = s
  self.cell_len[new_cid] = 1
  self.cell_start[cid] = s + 1
  self.cell_len[cid] = len - 1
  self.active.push_back(new_cid)
  self.in_active[new_cid] = true
}

// Initial degree-based refinement before general active-cell refinement
pub fn Partition::split_by_key(
  self : Partition,
  cid : Int,
  keys : Array[Int],
  trace_out : Array[Int],
) -> Unit {
  let s = self.cell_start[cid]
  let len = self.cell_len[cid]
  if len <= 1 {
    return
  }
  // Stable insertion sort on lab[s .. s + len] by keys[v]
  for i = s + 1; i < s + len; i = i + 1 {
    let v = self.lab[i]
    let kv = keys[v]
    let mut j = i - 1
    while j >= s && keys[self.lab[j]] > kv {
      let u = self.lab[j]
      self.lab[j + 1] = u
      self.inv[u] = j + 1
      j -= 1
    }
    self.lab[j + 1] = v
    self.inv[v] = j + 1
  }
  // Check if all keys are equal
  let first_k = keys[self.lab[s]]
  let mut all_same = true
  for i = s + 1; i < s + len; i = i + 1 {
    if keys[self.lab[i]] != first_k {
      all_same = false
      break
    }
  }
  if all_same {
    return
  }
  // Partition into contiguous runs
  let run_starts : Array[Int] = []
  let run_lens : Array[Int] = []
  let mut cur = s
  while cur < s + len {
    let k = keys[self.lab[cur]]
    let mut end_idx = cur + 1
    while end_idx < s + len && keys[self.lab[end_idx]] == k {
      end_idx += 1
    }
    run_starts.push(cur)
    run_lens.push(end_idx - cur)
    trace_out.push(k)
    trace_out.push(end_idx - cur)
    cur = end_idx
  }
  let num_runs = run_starts.length()
  let was_active = self.in_active[cid]
  let mut max_run = 0
  for r = 1; r < num_runs; r = r + 1 {
    if run_lens[r] > run_lens[max_run] {
      max_run = r
    }
  }
  // Run 0 reuses cid
  self.cell_start[cid] = run_starts[0]
  self.cell_len[cid] = run_lens[0]
  let sub_cids : Array[Int] = [cid]
  for r = 1; r < num_runs; r = r + 1 {
    let ncid = self.num_cells
    self.num_cells += 1
    self.cell_start[ncid] = run_starts[r]
    self.cell_len[ncid] = run_lens[r]
    for idx = run_starts[r]; idx < run_starts[r] + run_lens[r]; idx = idx + 1 {
      self.cell_of[self.lab[idx]] = ncid
    }
    sub_cids.push(ncid)
  }
  if was_active {
    // cid is already in active; push all newly created subcells
    for r = 1; r < num_runs; r = r + 1 {
      let c = sub_cids[r]
      self.active.push_back(c)
      self.in_active[c] = true
    }
  } else {
    // Push all subcells except max_run
    for r = 0; r < num_runs; r = r + 1 {
      if r != max_run {
        let c = sub_cids[r]
        self.active.push_back(c)
        self.in_active[c] = true
      }
    }
  }
}

// McKay-style equitable refinement. Returns structural trace vector for isomorphism-invariant pruning.
pub fn Partition::refine(self : Partition, g : Graph) -> Array[Int] {
  let n = self.n
  let trace : Array[Int] = []
  let deg_to_c = Array::make(n, 0)
  let touched_verts : Array[Int] = []
  let touched_cells : Array[Int] = []
  let cell_seen = Array::make(n, false)

  while !self.active.is_empty() {
    let cid = match self.active.pop_front() {
      Some(c) => c
      None => break
    }
    self.in_active[cid] = false
    let cs = self.cell_start[cid]
    let clen = self.cell_len[cid]
    trace.push(clen)

    // Accumulate neighbor counts from active cell cid
    for i = cs; i < cs + clen; i = i + 1 {
      let u = self.lab[i]
      let nbrs = g.adj[u]
      for j = 0; j < nbrs.length(); j = j + 1 {
        let v = nbrs[j]
        if deg_to_c[v] == 0 {
          touched_verts.push(v)
          let wc = self.cell_of[v]
          if self.cell_len[wc] > 1 && !cell_seen[wc] {
            cell_seen[wc] = true
            touched_cells.push(wc)
          }
        }
        deg_to_c[v] += 1
      }
    }

    // Sort touched_cells deterministically by cell_start so refinement order is independent of vertex IDs
    let tc_len = touched_cells.length()
    for i = 1; i < tc_len; i = i + 1 {
      let c = touched_cells[i]
      let ks = self.cell_start[c]
      let mut j = i - 1
      while j >= 0 && self.cell_start[touched_cells[j]] > ks {
        touched_cells[j + 1] = touched_cells[j]
        j -= 1
      }
      touched_cells[j + 1] = c
    }

    for i = 0; i < tc_len; i = i + 1 {
      let wc = touched_cells[i]
      cell_seen[wc] = false
      self.split_by_key(wc, deg_to_c, trace)
    }
    touched_cells.clear()

    for i = 0; i < touched_verts.length(); i = i + 1 {
      deg_to_c[touched_verts[i]] = 0
    }
    touched_verts.clear()

    if self.num_cells == n {
      while !self.active.is_empty() {
        let rem = self.active.pop_front()
        match rem {
          Some(c) => self.in_active[c] = false
          None => break
        }
      }
      break
    }
  }
  trace.push(-1)
  trace.push(self.num_cells)
  trace
}

pub fn Partition::select_target_cell(self : Partition, g : Graph) -> Int {
  // Select smallest non-singleton cell, tie-breaking by lowest cell_start (canonical order)
  let mut best_cid = -1
  let mut best_len = self.n + 1
  let mut best_start = self.n + 1
  let mut best_deg = -1
  for cid = 0; cid < self.num_cells; cid = cid + 1 {
    let len = self.cell_len[cid]
    if len > 1 {
      let s = self.cell_start[cid]
      let d = g.deg[self.lab[s]]
      if len < best_len ||
        (len == best_len && (d > best_deg || (d == best_deg && s < best_start))) {
        best_len = len
        best_cid = cid
        best_start = s
        best_deg = d
      }
    }
  }
  best_cid
}
