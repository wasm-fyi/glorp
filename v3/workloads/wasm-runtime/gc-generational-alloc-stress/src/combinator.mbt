// High-churn SKIBC / Turner Combinator Spine Reducer + Generational Tenured Pool.
//
// Allocates ephemeral spine frames, intermediate CApp nodes, and CShare indirection
// cells at a high rate in the WasmGC nursery, while maintaining a bounded sliding
// tenured generation (`TenuredPool`) backed by HashMap + Deque to exercise minor
// collection promotion and old->young write barriers.

pub struct TenuredPool {
  cache : @hashmap.HashMap[UInt64, CombTerm]
  ring : @deque.Deque[UInt64]
  max_entries : Int
}

pub fn TenuredPool::new(max_entries : Int) -> TenuredPool {
  {
    cache: @hashmap.HashMap([]),
    ring: @deque.Deque([], capacity=max_entries + 16),
    max_entries,
  }
}

pub fn TenuredPool::remember(
  self : TenuredPool,
  key : UInt64,
  term : CombTerm,
  stats : GenStats,
) -> Unit {
  if self.cache.contains(key) {
    stats.tenured_hits = stats.tenured_hits + 1
    return
  }
  self.cache.set(key, term)
  self.ring.push_back(key)
  while self.ring.length() > self.max_entries {
    match self.ring.pop_front() {
      Some(old_k) => self.cache.remove(old_k)
      None => break
    }
  }
}

pub fn TenuredPool::lookup(self : TenuredPool, key : UInt64) -> CombTerm? {
  self.cache.get(key)
}

// Rebuild application spine after a combinator reduction step (allocates fresh CApp chain)
fn rebuild_spine(head : CombTerm, spine : Array[CombTerm], stats : GenStats) -> CombTerm {
  let mut cur = head
  let mut i = spine.length() - 1
  while i >= 0 {
    cur = CApp(cur, spine[i])
    stats.alloc_nodes = stats.alloc_nodes + 1
    i = i - 1
  }
  cur
}

// Reduce combinator term to weak-head normal form (WHNF) using an explicit spine stack
pub fn reduce_comb_whnf(
  root : CombTerm,
  max_steps : Int,
  stats : GenStats,
) -> CombTerm {
  let spine : Array[CombTerm] = []
  let mut cur = root
  let mut steps = 0

  while steps < max_steps {
    match cur {
      CApp(f, a) => {
        spine.push(a)
        cur = f
      }
      CShare(cell) => {
        cur = cell.val
      }
      CI => {
        if spine.length() < 1 {
          break
        }
        let x = spine.pop().unwrap()
        cur = x
        steps = steps + 1
      }
      CK => {
        if spine.length() < 2 {
          break
        }
        let x = spine.pop().unwrap()
        ignore(spine.pop())
        cur = x
        steps = steps + 1
      }
      CS => {
        if spine.length() < 3 {
          break
        }
        let f = spine.pop().unwrap()
        let g = spine.pop().unwrap()
        let x = spine.pop().unwrap()
        // Share x via mutable CShare cell to exercise GC ref fields & write barriers
        let sx = CShare({ val: x })
        let gx = CApp(g, sx)
        spine.push(gx)
        spine.push(sx)
        cur = f
        stats.alloc_nodes = stats.alloc_nodes + 2
        steps = steps + 1
      }
      CB => {
        if spine.length() < 3 {
          break
        }
        let f = spine.pop().unwrap()
        let g = spine.pop().unwrap()
        let x = spine.pop().unwrap()
        let gx = CApp(g, x)
        spine.push(gx)
        cur = f
        stats.alloc_nodes = stats.alloc_nodes + 1
        steps = steps + 1
      }
      CC => {
        if spine.length() < 3 {
          break
        }
        let f = spine.pop().unwrap()
        let g = spine.pop().unwrap()
        let x = spine.pop().unwrap()
        spine.push(g)
        spine.push(x)
        cur = f
        steps = steps + 1
      }
      CSp => {
        // S' c f g x -> c (f x) (g x)
        if spine.length() < 4 {
          break
        }
        let c = spine.pop().unwrap()
        let f = spine.pop().unwrap()
        let g = spine.pop().unwrap()
        let x = spine.pop().unwrap()
        let sx = CShare({ val: x })
        spine.push(CApp(g, sx))
        spine.push(CApp(f, sx))
        cur = c
        stats.alloc_nodes = stats.alloc_nodes + 3
        steps = steps + 1
      }
      CBp => {
        // B' c f g x -> c f (g x)
        if spine.length() < 4 {
          break
        }
        let c = spine.pop().unwrap()
        let f = spine.pop().unwrap()
        let g = spine.pop().unwrap()
        let x = spine.pop().unwrap()
        spine.push(CApp(g, x))
        spine.push(f)
        cur = c
        stats.alloc_nodes = stats.alloc_nodes + 1
        steps = steps + 1
      }
      CCp => {
        // C' c f g x -> c (f x) g
        if spine.length() < 4 {
          break
        }
        let c = spine.pop().unwrap()
        let f = spine.pop().unwrap()
        let g = spine.pop().unwrap()
        let x = spine.pop().unwrap()
        spine.push(g)
        spine.push(CApp(f, x))
        cur = c
        stats.alloc_nodes = stats.alloc_nodes + 1
        steps = steps + 1
      }
      CY => {
        if spine.length() < 1 {
          break
        }
        let f = spine.pop().unwrap()
        let yf = CApp(CY, f)
        spine.push(yf)
        cur = f
        stats.alloc_nodes = stats.alloc_nodes + 1
        steps = steps + 1
      }
      CSucc => {
        if spine.length() < 1 {
          break
        }
        let arg = spine.pop().unwrap()
        let red_arg = reduce_comb_whnf(arg, max_steps - steps, stats)
        match red_arg {
          CInt(n) => {
            cur = CInt(n + 1)
            stats.alloc_nodes = stats.alloc_nodes + 1
            steps = steps + 1
          }
          CZero => {
            cur = CInt(1)
            stats.alloc_nodes = stats.alloc_nodes + 1
            steps = steps + 1
          }
          other => {
            cur = CApp(CSucc, other)
            stats.alloc_nodes = stats.alloc_nodes + 1
            break
          }
        }
      }
      CZero => {
        cur = CInt(0)
        stats.alloc_nodes = stats.alloc_nodes + 1
        break
      }
      CInt(_) => break
    }
  }

  stats.comb_steps = stats.comb_steps + steps
  rebuild_spine(cur, spine, stats)
}

// Evaluate a Church numeral combinator by applying it to `CSucc` and `CInt(0)`
pub fn eval_church_comb(
  church : CombTerm,
  pool : TenuredPool,
  max_steps : Int,
  stats : GenStats,
) -> Int {
  let key = hash_comb(church, 0)
  let app = CApp(CApp(church, CSucc), CInt(0))
  stats.alloc_nodes = stats.alloc_nodes + 2
  let res = reduce_comb_whnf(app, max_steps, stats)
  pool.remember(key, res, stats)
  match res {
    CInt(n) => n
    _ => -1
  }
}
