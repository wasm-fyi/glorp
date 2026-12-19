// Explicit-state Kripke structure models for concurrent protocols

priv struct KripkeModel {
  num_states : Int
  init_states : Array[Int]
  adj : Array[Array[Int]]
  ap_masks : Array[Int]
}

// Generic BFS state-space builder from packed Int state keys
fn build_kripke_bfs(
  init_keys : Array[Int],
  step_fn : (Int) -> Array[Int],
  ap_fn : (Int) -> Int,
) -> KripkeModel {
  let key_to_id : @hashmap.HashMap[Int, Int] = @hashmap.HashMap([])
  let queue : @deque.Deque[Int] = @deque.Deque([])
  let keys : Array[Int] = []
  let adj : Array[Array[Int]] = []
  let ap_masks : Array[Int] = []
  let init_ids : Array[Int] = []

  for i = 0; i < init_keys.length(); i = i + 1 {
    let k = init_keys[i]
    match key_to_id.get(k) {
      Some(id) => init_ids.push(id)
      None => {
        let id = keys.length()
        key_to_id.set(k, id)
        keys.push(k)
        adj.push([])
        ap_masks.push(ap_fn(k))
        init_ids.push(id)
        queue.push_back(id)
      }
    }
  }

  while !queue.is_empty() {
    let u = queue.pop_front().unwrap()
    let uk = keys[u]
    let next_keys = step_fn(uk)
    if next_keys.length() == 0 {
      // Total Kripke structure: add self-loop on sink state
      adj[u].push(u)
    } else {
      for j = 0; j < next_keys.length(); j = j + 1 {
        let vk = next_keys[j]
        let v = match key_to_id.get(vk) {
          Some(id) => id
          None => {
            let id = keys.length()
            key_to_id.set(vk, id)
            keys.push(vk)
            adj.push([])
            ap_masks.push(ap_fn(vk))
            queue.push_back(id)
            id
          }
        }
        if !adj[u].contains(v) {
          adj[u].push(v)
        }
      }
    }
  }

  { num_states: keys.length(), init_states: init_ids, adj, ap_masks }
}

// Atomic Proposition bit assignments:
// 0: crit0, 1: crit1, 2: req0, 3: req1, 4: fair_progress0, 5: fair_progress1
// 6: delivered, 7: error_flag

// Protocol 1: Peterson's 2-process mutual exclusion
// State packing: pc0 (0..4), pc1 (0..4), flag0 (0..1), flag1 (0..1), turn (0..1), last_proc (0..1)
// pc states:
// 0: non-critical (can stay or set flag=1 -> 1)
// 1: flag=1, set turn=other -> 2
// 2: wait while (flag_other==1 && turn==other) -> 3
// 3: critical section -> 4
// 4: exit, flag=0 -> 0
fn pack_peterson(pc0 : Int, pc1 : Int, f0 : Int, f1 : Int, turn : Int, last : Int) -> Int {
  pc0 | (pc1 << 4) | (f0 << 8) | (f1 << 9) | (turn << 10) | (last << 11)
}

fn build_peterson_model(with_progress_hint : Bool) -> KripkeModel {
  let init = [pack_peterson(0, 0, 0, 0, 0, 0)]
  let step_fn = fn(k : Int) -> Array[Int] {
    let pc0 = k & 0xf
    let pc1 = (k >> 4) & 0xf
    let f0 = (k >> 8) & 1
    let f1 = (k >> 9) & 1
    let turn = (k >> 10) & 1
    let out : Array[Int] = []

    // Process 0 step
    match pc0 {
      0 => {
        out.push(pack_peterson(0, pc1, f0, f1, turn, 0))
        out.push(pack_peterson(1, pc1, 1, f1, turn, 0))
      }
      1 => out.push(pack_peterson(2, pc1, f0, f1, 1, 0))
      2 => {
        if !(f1 == 1 && turn == 1) {
          out.push(pack_peterson(3, pc1, f0, f1, turn, 0))
        } else if with_progress_hint {
          // Stutter wait edge
          out.push(pack_peterson(2, pc1, f0, f1, turn, 0))
        }
      }
      3 => out.push(pack_peterson(4, pc1, f0, f1, turn, 0))
      _ => out.push(pack_peterson(0, pc1, 0, f1, turn, 0))
    }

    // Process 1 step
    match pc1 {
      0 => {
        out.push(pack_peterson(pc0, 0, f0, f1, turn, 1))
        out.push(pack_peterson(pc0, 1, f0, 1, turn, 1))
      }
      1 => out.push(pack_peterson(pc0, 2, f0, f1, 0, 1))
      2 => {
        if !(f0 == 1 && turn == 0) {
          out.push(pack_peterson(pc0, 3, f0, f1, turn, 1))
        } else if with_progress_hint {
          out.push(pack_peterson(pc0, 2, f0, f1, turn, 1))
        }
      }
      3 => out.push(pack_peterson(pc0, 4, f0, f1, turn, 1))
      _ => out.push(pack_peterson(pc0, 0, f0, 0, turn, 1))
    }
    out
  }

  let ap_fn = fn(k : Int) -> Int {
    let pc0 = k & 0xf
    let pc1 = (k >> 4) & 0xf
    let last = (k >> 11) & 1
    let mut m = 0
    if pc0 == 3 { m = m | (1 << 0) }
    if pc1 == 3 { m = m | (1 << 1) }
    if pc0 == 1 || pc0 == 2 { m = m | (1 << 2) }
    if pc1 == 1 || pc1 == 2 { m = m | (1 << 3) }
    if last == 0 { m = m | (1 << 4) } else { m = m | (1 << 5) }
    m
  }

  build_kripke_bfs(init, step_fn, ap_fn)
}

// Protocol 2: Buggy mutual exclusion (reads other flag BEFORE setting own flag)
// pc: 0=idle, 1=check_other==0, 2=set_own=1, 3=crit, 4=reset_own=0
fn pack_buggy_mutex(pc0 : Int, pc1 : Int, f0 : Int, f1 : Int) -> Int {
  pc0 | (pc1 << 4) | (f0 << 8) | (f1 << 9)
}

fn build_buggy_mutex_model() -> KripkeModel {
  let init = [pack_buggy_mutex(0, 0, 0, 0)]
  let step_fn = fn(k : Int) -> Array[Int] {
    let pc0 = k & 0xf
    let pc1 = (k >> 4) & 0xf
    let f0 = (k >> 8) & 1
    let f1 = (k >> 9) & 1
    let out : Array[Int] = []
    match pc0 {
      0 => {
        out.push(pack_buggy_mutex(0, pc1, f0, f1))
        out.push(pack_buggy_mutex(1, pc1, f0, f1))
      }
      1 => {
        if f1 == 0 {
          out.push(pack_buggy_mutex(2, pc1, f0, f1))
        } else {
          out.push(pack_buggy_mutex(1, pc1, f0, f1))
        }
      }
      2 => out.push(pack_buggy_mutex(3, pc1, 1, f1))
      3 => out.push(pack_buggy_mutex(4, pc1, f0, f1))
      _ => out.push(pack_buggy_mutex(0, pc1, 0, f1))
    }
    match pc1 {
      0 => {
        out.push(pack_buggy_mutex(pc0, 0, f0, f1))
        out.push(pack_buggy_mutex(pc0, 1, f0, f1))
      }
      1 => {
        if f0 == 0 {
          out.push(pack_buggy_mutex(pc0, 2, f0, f1))
        } else {
          out.push(pack_buggy_mutex(pc0, 1, f0, f1))
        }
      }
      2 => out.push(pack_buggy_mutex(pc0, 3, f0, 1))
      3 => out.push(pack_buggy_mutex(pc0, 4, f0, f1))
      _ => out.push(pack_buggy_mutex(pc0, 0, f0, 0))
    }
    out
  }
  let ap_fn = fn(k : Int) -> Int {
    let pc0 = k & 0xf
    let pc1 = (k >> 4) & 0xf
    let mut m = 0
    if pc0 == 3 { m = m | (1 << 0) }
    if pc1 == 3 { m = m | (1 << 1) }
    if pc0 == 1 || pc0 == 2 { m = m | (1 << 2) }
    if pc1 == 1 || pc1 == 2 { m = m | (1 << 3) }
    m
  }
  build_kripke_bfs(init, step_fn, ap_fn)
}

// Protocol 3: Alternating Bit Protocol (ABP) with 1-slot lossy/reordering channels
// s_bit (0..1), s_wait (0..1), r_bit (0..1), ch_fwd (0=empty,1=0,2=1), ch_ack (0=empty,1=0,2=1), delivered_pulse (0..1), msg_seq (0..3)
fn pack_abp(sb : Int, sw : Int, rb : Int, fwd : Int, ack : Int, deliv : Int, seq : Int) -> Int {
  sb | (sw << 1) | (rb << 2) | (fwd << 3) | (ack << 5) | (deliv << 7) | (seq << 8)
}

fn build_abp_model() -> KripkeModel {
  let init = [pack_abp(0, 0, 0, 0, 0, 0, 0)]
  let step_fn = fn(k : Int) -> Array[Int] {
    let sb = k & 1
    let sw = (k >> 1) & 1
    let rb = (k >> 2) & 1
    let fwd = (k >> 3) & 3
    let ack = (k >> 5) & 3
    let seq = (k >> 8) & 3
    let out : Array[Int] = []

    // Sender send / retransmit
    if sw == 0 {
      // Send new message with bit sb
      out.push(pack_abp(sb, 1, rb, sb + 1, ack, 0, seq))
    } else {
      // Retransmit if fwd empty
      if fwd == 0 {
        out.push(pack_abp(sb, 1, rb, sb + 1, ack, 0, seq))
      }
      // Receive ack
      if ack != 0 {
        let ab = ack - 1
        if ab == sb {
          out.push(pack_abp(1 - sb, 0, rb, fwd, 0, 0, (seq + 1) & 3))
        } else {
          out.push(pack_abp(sb, 1, rb, fwd, 0, 0, seq))
        }
      }
    }

    // Receiver
    if fwd != 0 {
      let mb = fwd - 1
      if mb == rb {
        // Deliver new message, toggle rb, send ack = mb
        out.push(pack_abp(sb, sw, 1 - rb, 0, mb + 1, 1, seq))
      } else {
        // Duplicate message, re-ack mb
        out.push(pack_abp(sb, sw, rb, 0, mb + 1, 0, seq))
      }
    }

    // Channel loss (non-deterministic drop of fwd or ack)
    if fwd != 0 {
      out.push(pack_abp(sb, sw, rb, 0, ack, 0, seq))
    }
    if ack != 0 {
      out.push(pack_abp(sb, sw, rb, fwd, 0, 0, seq))
    }

    out
  }

  let ap_fn = fn(k : Int) -> Int {
    let sb = k & 1
    let sw = (k >> 1) & 1
    let rb = (k >> 2) & 1
    let deliv = (k >> 7) & 1
    let mut m = 0
    if sw == 1 { m = m | (1 << 2) } // req0 = sender waiting for ack
    if deliv == 1 { m = m | (1 << 6) } // delivered
    if sb == rb && sw == 0 { m = m | (1 << 0) } // synchronized idle
    // Detect impossible state: delivered while sender isn't waiting (sw == 0)
    if deliv == 1 && sw == 0 { m = m | (1 << 7) }
    m
  }

  build_kripke_bfs(init, step_fn, ap_fn)
}

// Protocol 4: 4-slot Bounded Producer-Consumer with Binary Mutex & Counting Semaphores
// pc_p (0..3), pc_c (0..3), buf_cnt (0..4), mutex (0..1)
// pc_p: 0=produce_item, 1=wait_space(cnt<4), 2=wait_mutex, 3=push_and_release
// pc_c: 0=wait_item(cnt>0), 1=wait_mutex, 2=pop_and_release, 3=consume_item
fn pack_prodcons(pp : Int, pc : Int, cnt : Int, mtx : Int) -> Int {
  pp | (pc << 3) | (cnt << 6) | (mtx << 10)
}

fn build_prodcons_model() -> KripkeModel {
  let init = [pack_prodcons(0, 0, 0, 1)]
  let step_fn = fn(k : Int) -> Array[Int] {
    let pp = k & 7
    let pc = (k >> 3) & 7
    let cnt = (k >> 6) & 15
    let mtx = (k >> 10) & 1
    let out : Array[Int] = []

    // Producer
    match pp {
      0 => out.push(pack_prodcons(1, pc, cnt, mtx))
      1 => if cnt < 4 { out.push(pack_prodcons(2, pc, cnt, mtx)) }
      2 => if mtx == 1 { out.push(pack_prodcons(3, pc, cnt, 0)) }
      _ => out.push(pack_prodcons(0, pc, cnt + 1, 1))
    }

    // Consumer
    match pc {
      0 => if cnt > 0 { out.push(pack_prodcons(pp, 1, cnt, mtx)) }
      1 => if mtx == 1 { out.push(pack_prodcons(pp, 2, cnt, 0)) }
      2 => out.push(pack_prodcons(pp, 3, cnt - 1, 1))
      _ => out.push(pack_prodcons(pp, 0, cnt, mtx))
    }

    out
  }

  let ap_fn = fn(k : Int) -> Int {
    let pp = k & 7
    let pc = (k >> 3) & 7
    let cnt = (k >> 6) & 15
    let mut m = 0
    if pp == 3 { m = m | (1 << 0) } // crit0: producer in CS
    if pc == 2 { m = m | (1 << 1) } // crit1: consumer in CS
    if pp == 1 || pp == 2 { m = m | (1 << 2) } // req0
    if pc == 0 || pc == 1 { m = m | (1 << 3) } // req1
    if cnt < 0 || cnt > 4 { m = m | (1 << 7) } // error_flag: overflow/underflow
    if cnt == 4 { m = m | (1 << 6) } // buffer full
    m
  }

  build_kripke_bfs(init, step_fn, ap_fn)
}
