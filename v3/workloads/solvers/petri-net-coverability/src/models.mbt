// Concurrent Petri Net Benchmark Models

fn empty_matrix(nt : Int, np : Int) -> Array[Array[Int]] {
  Array::makei(nt, fn(_) { Array::make(np, 0) })
}

// Model 1: Bounded Producer-Consumer with Binary Mutex and Buffer Cap = 4
// Places:
// 0: P_ready, 1: P_wait_mtx, 2: P_cs
// 3: C_wait_item, 4: C_wait_mtx, 5: C_cs
// 6: mutex (1), 7: empty_slots (4), 8: full_slots (0)
fn model_bounded_prod_cons() -> PetriNet {
  let np = 9
  let nt = 6
  let pre = empty_matrix(nt, np)
  let post = empty_matrix(nt, np)

  // t0: P produce item & check empty slot
  pre[0][0] = 1; pre[0][7] = 1; post[0][1] = 1
  // t1: P acquire mutex -> P_cs
  pre[1][1] = 1; pre[1][6] = 1; post[1][2] = 1
  // t2: P deposit item & release mutex
  pre[2][2] = 1; post[2][0] = 1; post[2][6] = 1; post[2][8] = 1
  // t3: C check full slot
  pre[3][3] = 1; pre[3][8] = 1; post[3][4] = 1
  // t4: C acquire mutex -> C_cs
  pre[4][4] = 1; pre[4][6] = 1; post[4][5] = 1
  // t5: C remove item & release mutex
  pre[5][5] = 1; post[5][3] = 1; post[5][6] = 1; post[5][7] = 1

  let m0 = [1, 0, 0, 1, 0, 0, 1, 4, 0]
  { num_places: np, num_trans: nt, pre, post, m0 }
}

// Model 2: 4-Dining Philosophers (deadlock-prone naive left-then-right pickup)
// Places per phil i in 0..3:
//   think_i = i, wait_right_i = 4 + i, eat_i = 8 + i, fork_i = 12 + i
fn model_dining_philosophers_4() -> PetriNet {
  let np = 16
  let nt = 12
  let pre = empty_matrix(nt, np)
  let post = empty_matrix(nt, np)

  for i = 0; i < 4; i = i + 1 {
    let left_fork = 12 + i
    let right_fork = 12 + ((i + 1) % 4)
    let t_pick_l = i * 3
    let t_pick_r = i * 3 + 1
    let t_release = i * 3 + 2

    pre[t_pick_l][i] = 1; pre[t_pick_l][left_fork] = 1
    post[t_pick_l][4 + i] = 1

    pre[t_pick_r][4 + i] = 1; pre[t_pick_r][right_fork] = 1
    post[t_pick_r][8 + i] = 1

    pre[t_release][8 + i] = 1
    post[t_release][i] = 1; post[t_release][left_fork] = 1; post[t_release][right_fork] = 1
  }

  let m0 = [
    1, 1, 1, 1, // think
    0, 0, 0, 0, // wait_right
    0, 0, 0, 0, // eat
    1, 1, 1, 1, // forks
  ]
  { num_places: np, num_trans: nt, pre, post, m0 }
}

// Model 3: Readers-Writers (max 3 readers, strict mutual exclusion with writer)
// Places:
// 0: readers_idle (3), 1: readers_active (0)
// 2: writers_idle (2), 3: writers_active (0)
// 4: rw_tokens (3)  -- reader takes 1 token, writer takes all 3 tokens!
fn model_readers_writers() -> PetriNet {
  let np = 5
  let nt = 4
  let pre = empty_matrix(nt, np)
  let post = empty_matrix(nt, np)

  // t0: reader enter
  pre[0][0] = 1; pre[0][4] = 1; post[0][1] = 1
  // t1: reader exit
  pre[1][1] = 1; post[1][0] = 1; post[1][4] = 1
  // t2: writer enter (needs all 3 rw_tokens)
  pre[2][2] = 1; pre[2][4] = 3; post[2][3] = 1
  // t3: writer exit
  pre[3][3] = 1; post[3][2] = 1; post[3][4] = 3

  let m0 = [3, 0, 2, 0, 3]
  { num_places: np, num_trans: nt, pre, post, m0 }
}

// Model 4: Unbounded Manufacturing Assembly Pipeline (exercises Karp-Miller omega acceleration!)
// Places:
// 0: M1_idle (2), 1: M1_busy (0), 2: buf_A (0) [UNBOUNDED!], 3: M2_idle (1), 4: M2_busy (0), 5: finished (0) [UNBOUNDED!]
fn model_unbounded_pipeline() -> PetriNet {
  let np = 6
  let nt = 4
  let pre = empty_matrix(nt, np)
  let post = empty_matrix(nt, np)

  // t0: M1 start job
  pre[0][0] = 1; post[0][1] = 1
  // t1: M1 finish -> deposits into buf_A
  pre[1][1] = 1; post[1][0] = 1; post[1][2] = 1
  // t2: M2 pick from buf_A
  pre[2][2] = 1; pre[2][3] = 1; post[2][4] = 1
  // t3: M2 finish -> deposits into finished
  pre[3][4] = 1; post[3][3] = 1; post[3][5] = 1

  let m0 = [2, 0, 0, 1, 0, 0]
  { num_places: np, num_trans: nt, pre, post, m0 }
}

// Model 5: 4-Node Token Ring Protocol (bounded, live, 0 dead transitions)
// Places: node_idle[0..3] = 0..3, node_tx[0..3] = 4..7, token_at[0..3] = 8..11
fn model_token_ring_4() -> PetriNet {
  let np = 12
  let nt = 8
  let pre = empty_matrix(nt, np)
  let post = empty_matrix(nt, np)

  for i = 0; i < 4; i = i + 1 {
    let t_acquire = i * 2
    let t_pass = i * 2 + 1
    let next_i = (i + 1) % 4
    pre[t_acquire][i] = 1; pre[t_acquire][8 + i] = 1
    post[t_acquire][4 + i] = 1

    pre[t_pass][4 + i] = 1
    post[t_pass][i] = 1; post[t_pass][8 + next_i] = 1
  }

  let m0 = [
    1, 1, 1, 1, // idle
    0, 0, 0, 0, // tx
    1, 0, 0, 0, // single token at node 0
  ]
  { num_places: np, num_trans: nt, pre, post, m0 }
}
