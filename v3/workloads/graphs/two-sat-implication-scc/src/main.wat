(module
  ;; ==========================================================================
  ;; two-sat-implication-scc: Linear-time 2-SAT solver via Tarjan SCC on a
  ;; 2N-literal implication CSR graph in pure Wasm 3.0 WAT.
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - gc                         (struct, array, struct.new/get/set, array.new/get/set)
  ;;   - typed-function-references  ((ref $step_fn), (ref $builder_fn), call_ref, return_call_ref)
  ;;   - tail-call                  (return_call, return_call_ref zero-stack-growth DFS)
  ;;
  ;; Zero linear memory, zero host imports, 100% deterministic & idempotent.
  ;; ==========================================================================

  ;; WasmGC heap types
  (type $i32_arr (array (mut i32)))

  ;; 2N-literal implication CSR graph + original 2-CNF clauses (a \/ b)
  ;; Literal encoding: var v -> 2*v (true), 2*v + 1 (negated); neg(l) = l ^ 1
  (type $csr_graph (struct
    (field $n_vars i32)
    (field $n_lits i32)
    (field $n_clauses i32)
    (field $head (ref $i32_arr))
    (field $to (ref $i32_arr))
    (field $ca (ref $i32_arr))
    (field $cb (ref $i32_arr))
  ))

  ;; Iterative Tarjan SCC state stored entirely in WasmGC structs/arrays
  (type $tarjan_state (struct
    (field $g (ref $csr_graph))
    (field $disc (ref $i32_arr))
    (field $low (ref $i32_arr))
    (field $on_stk (ref $i32_arr))
    (field $scc_stk (ref $i32_arr))
    (field $comp (ref $i32_arr))
    (field $dfs_u (ref $i32_arr))
    (field $dfs_ei (ref $i32_arr))
    (field $timer (mut i32))
    (field $scc_sp (mut i32))
    (field $comp_cnt (mut i32))
    (field $dfs_sp (mut i32))
  ))

  ;; Typed function references for Tarjan DFS state transitions and formula builders
  (type $step_fn (func (param (ref $tarjan_state)) (result i32)))
  (type $builder_fn (func (param i32 i32) (result (ref $csr_graph))))

  ;; Declare functions referenced via ref.func
  (elem declare func $dfs_enter $dfs_scan $dfs_finish)
  (elem declare func $gen_planted_sat $gen_bipartite_2color $gen_odd_cycle_unsat $gen_implication_ladder)

  ;; Typed dispatch table of 4 2-CNF formula generator families
  (table $gen_tbl 4 (ref $builder_fn) (ref.func $gen_planted_sat))
  (elem (i32.const 0) (ref $builder_fn)
    (ref.func $gen_planted_sat)
    (ref.func $gen_bipartite_2color)
    (ref.func $gen_odd_cycle_unsat)
    (ref.func $gen_implication_ladder)
  )

  ;; --------------------------------------------------------------------------
  ;; Deterministic LCG PRNG & FNV-1a 64-bit mixing helpers
  ;; --------------------------------------------------------------------------
  (func $lcg_next (param $s i32) (result i32)
    (i32.add
      (i32.mul (local.get $s) (i32.const 1664525))
      (i32.const 1013904223)
    )
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Build 2N-literal CSR implication graph from clause arrays (ca, cb)
  ;; Each clause (a \/ b) adds two directed arcs: (~a -> b) and (~b -> a).
  ;; --------------------------------------------------------------------------
  (func $build_csr (param $n_vars i32) (param $n_clauses i32)
                   (param $ca (ref $i32_arr)) (param $cb (ref $i32_arr))
                   (result (ref $csr_graph))
    (local $n_lits i32)
    (local $head (ref $i32_arr))
    (local $pos (ref $i32_arr))
    (local $to (ref $i32_arr))
    (local $i i32)
    (local $a i32)
    (local $b i32)
    (local $na i32)
    (local $nb i32)
    (local $p i32)

    (local.set $n_lits (i32.shl (local.get $n_vars) (i32.const 1)))
    (local.set $head (array.new $i32_arr (i32.const 0) (i32.add (local.get $n_lits) (i32.const 1))))
    (local.set $pos  (array.new $i32_arr (i32.const 0) (local.get $n_lits)))
    (local.set $to   (array.new $i32_arr (i32.const 0) (i32.shl (local.get $n_clauses) (i32.const 1))))

    ;; Pass 1: count out-degrees of ~a and ~b
    (local.set $i (i32.const 0))
    (block $b1
      (loop $l1
        (br_if $b1 (i32.ge_u (local.get $i) (local.get $n_clauses)))
        (local.set $na (i32.xor (array.get $i32_arr (local.get $ca) (local.get $i)) (i32.const 1)))
        (local.set $nb (i32.xor (array.get $i32_arr (local.get $cb) (local.get $i)) (i32.const 1)))
        (array.set $i32_arr (local.get $head) (i32.add (local.get $na) (i32.const 1))
          (i32.add (array.get $i32_arr (local.get $head) (i32.add (local.get $na) (i32.const 1))) (i32.const 1)))
        (array.set $i32_arr (local.get $head) (i32.add (local.get $nb) (i32.const 1))
          (i32.add (array.get $i32_arr (local.get $head) (i32.add (local.get $nb) (i32.const 1))) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l1)
      )
    )

    ;; Prefix sums into head[] and copy write cursors into pos[]
    (local.set $i (i32.const 0))
    (block $b2
      (loop $l2
        (br_if $b2 (i32.ge_u (local.get $i) (local.get $n_lits)))
        (local.set $p (array.get $i32_arr (local.get $head) (local.get $i)))
        (array.set $i32_arr (local.get $pos) (local.get $i) (local.get $p))
        (array.set $i32_arr (local.get $head) (i32.add (local.get $i) (i32.const 1))
          (i32.add (local.get $p) (array.get $i32_arr (local.get $head) (i32.add (local.get $i) (i32.const 1)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l2)
      )
    )

    ;; Pass 2: scatter directed implication arcs (~a -> b) and (~b -> a)
    (local.set $i (i32.const 0))
    (block $b3
      (loop $l3
        (br_if $b3 (i32.ge_u (local.get $i) (local.get $n_clauses)))
        (local.set $a (array.get $i32_arr (local.get $ca) (local.get $i)))
        (local.set $b (array.get $i32_arr (local.get $cb) (local.get $i)))
        (local.set $na (i32.xor (local.get $a) (i32.const 1)))
        (local.set $nb (i32.xor (local.get $b) (i32.const 1)))

        ;; ~a -> b
        (local.set $p (array.get $i32_arr (local.get $pos) (local.get $na)))
        (array.set $i32_arr (local.get $to) (local.get $p) (local.get $b))
        (array.set $i32_arr (local.get $pos) (local.get $na) (i32.add (local.get $p) (i32.const 1)))

        ;; ~b -> a
        (local.set $p (array.get $i32_arr (local.get $pos) (local.get $nb)))
        (array.set $i32_arr (local.get $to) (local.get $p) (local.get $a))
        (array.set $i32_arr (local.get $pos) (local.get $nb) (i32.add (local.get $p) (i32.const 1)))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l3)
      )
    )

    (struct.new $csr_graph
      (local.get $n_vars)
      (local.get $n_lits)
      (local.get $n_clauses)
      (local.get $head)
      (local.get $to)
      (local.get $ca)
      (local.get $cb)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Generator 0: Planted-assignment random 2-CNF (3*N clauses, guaranteed SAT)
  ;; --------------------------------------------------------------------------
  (func $gen_planted_sat (type $builder_fn)
    (local $m i32)
    (local $sol (ref $i32_arr))
    (local $ca (ref $i32_arr))
    (local $cb (ref $i32_arr))
    (local $rng i32)
    (local $i i32)
    (local $u i32)
    (local $v i32)
    (local $lu i32)
    (local $lv i32)
    (local $val_u i32)
    (local $val_v i32)

    (local.set $m (i32.mul (local.get 0) (i32.const 3)))
    (local.set $sol (array.new $i32_arr (i32.const 0) (local.get 0)))
    (local.set $ca (array.new $i32_arr (i32.const 0) (local.get $m)))
    (local.set $cb (array.new $i32_arr (i32.const 0) (local.get $m)))
    (local.set $rng (i32.xor (local.get 1) (i32.const 0x51A79001)))

    ;; Sample planted truth assignment sol[0..n-1]
    (local.set $i (i32.const 0))
    (block $bs
      (loop $ls
        (br_if $bs (i32.ge_u (local.get $i) (local.get 0)))
        (local.set $rng (call $lcg_next (local.get $rng)))
        (array.set $i32_arr (local.get $sol) (local.get $i)
          (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $ls)
      )
    )

    ;; Generate M clauses satisfied by sol[]
    (local.set $i (i32.const 0))
    (block $bc
      (loop $lc
        (br_if $bc (i32.ge_u (local.get $i) (local.get $m)))
        (local.set $rng (call $lcg_next (local.get $rng)))
        (local.set $u (i32.rem_u (i32.shr_u (local.get $rng) (i32.const 8)) (local.get 0)))
        (local.set $rng (call $lcg_next (local.get $rng)))
        (local.set $v (i32.rem_u (i32.shr_u (local.get $rng) (i32.const 8)) (local.get 0)))
        (if (i32.eq (local.get $u) (local.get $v))
          (then (local.set $v (i32.rem_u (i32.add (local.get $u) (i32.const 1)) (local.get 0))))
        )
        (local.set $rng (call $lcg_next (local.get $rng)))
        (local.set $lu (i32.or (i32.shl (local.get $u) (i32.const 1))
                               (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.const 1))))
        (local.set $lv (i32.or (i32.shl (local.get $v) (i32.const 1))
                               (i32.and (i32.shr_u (local.get $rng) (i32.const 13)) (i32.const 1))))
        ;; Evaluate under planted assignment: val(lit) = sol[var] ^ (lit & 1)
        (local.set $val_u (i32.xor (array.get $i32_arr (local.get $sol) (local.get $u))
                                   (i32.and (local.get $lu) (i32.const 1))))
        (local.set $val_v (i32.xor (array.get $i32_arr (local.get $sol) (local.get $v))
                                   (i32.and (local.get $lv) (i32.const 1))))
        ;; If both literals evaluate to 0 under sol, flip one literal so clause is satisfied
        (if (i32.eqz (i32.or (local.get $val_u) (local.get $val_v)))
          (then
            (if (i32.and (local.get $i) (i32.const 1))
              (then (local.set $lu (i32.xor (local.get $lu) (i32.const 1))))
              (else (local.set $lv (i32.xor (local.get $lv) (i32.const 1))))
            )
          )
        )
        (array.set $i32_arr (local.get $ca) (local.get $i) (local.get $lu))
        (array.set $i32_arr (local.get $cb) (local.get $i) (local.get $lv))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lc)
      )
    )

    (return_call $build_csr (local.get 0) (local.get $m) (local.get $ca) (local.get $cb))
  )

  ;; --------------------------------------------------------------------------
  ;; Generator 1: Bipartite 2-coloring encoded as 2-SAT (even cycle + chords, SAT)
  ;; Edge (u, v) of opposite parity -> (u \/ v) /\ (~u \/ ~v)
  ;; --------------------------------------------------------------------------
  (func $gen_bipartite_2color (type $builder_fn)
    (local $m i32)
    (local $ca (ref $i32_arr))
    (local $cb (ref $i32_arr))
    (local $i i32)
    (local $u i32)
    (local $v i32)
    (local $c i32)
    (local $rng i32)

    ;; 2*N cycle edges (2 clauses each -> 2*N clauses? No, N edges * 2 + N/2 chords * 2 = 3*N clauses)
    (local.set $m (i32.mul (local.get 0) (i32.const 3)))
    (local.set $ca (array.new $i32_arr (i32.const 0) (local.get $m)))
    (local.set $cb (array.new $i32_arr (i32.const 0) (local.get $m)))
    (local.set $rng (i32.xor (local.get 1) (i32.const 0xB1BA2002)))
    (local.set $c (i32.const 0))

    ;; Even ring 0-1-2-...-(N-1)-0 (N is even, so alternating parity!)
    (local.set $i (i32.const 0))
    (block $br
      (loop $lr
        (br_if $br (i32.ge_u (local.get $i) (local.get 0)))
        (local.set $u (local.get $i))
        (local.set $v (i32.rem_u (i32.add (local.get $i) (i32.const 1)) (local.get 0)))
        ;; (u \/ v)
        (array.set $i32_arr (local.get $ca) (local.get $c) (i32.shl (local.get $u) (i32.const 1)))
        (array.set $i32_arr (local.get $cb) (local.get $c) (i32.shl (local.get $v) (i32.const 1)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        ;; (~u \/ ~v)
        (array.set $i32_arr (local.get $ca) (local.get $c) (i32.or (i32.shl (local.get $u) (i32.const 1)) (i32.const 1)))
        (array.set $i32_arr (local.get $cb) (local.get $c) (i32.or (i32.shl (local.get $v) (i32.const 1)) (i32.const 1)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lr)
      )
    )

    ;; Add N/2 deterministic opposite-parity bipartite chords (each adds 2 clauses -> total 3*N)
    (local.set $i (i32.const 0))
    (block $bch
      (loop $lch
        (br_if $bch (i32.ge_u (local.get $c) (local.get $m)))
        (local.set $rng (call $lcg_next (local.get $rng)))
        ;; Even vertex u, odd vertex v
        (local.set $u (i32.and (i32.rem_u (i32.shr_u (local.get $rng) (i32.const 8)) (local.get 0)) (i32.const -2)))
        (local.set $rng (call $lcg_next (local.get $rng)))
        (local.set $v (i32.or (i32.and (i32.rem_u (i32.shr_u (local.get $rng) (i32.const 8)) (local.get 0)) (i32.const -2)) (i32.const 1)))
        (array.set $i32_arr (local.get $ca) (local.get $c) (i32.shl (local.get $u) (i32.const 1)))
        (array.set $i32_arr (local.get $cb) (local.get $c) (i32.shl (local.get $v) (i32.const 1)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (array.set $i32_arr (local.get $ca) (local.get $c) (i32.or (i32.shl (local.get $u) (i32.const 1)) (i32.const 1)))
        (array.set $i32_arr (local.get $cb) (local.get $c) (i32.or (i32.shl (local.get $v) (i32.const 1)) (i32.const 1)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $lch)
      )
    )

    (return_call $build_csr (local.get 0) (local.get $m) (local.get $ca) (local.get $cb))
  )

  ;; --------------------------------------------------------------------------
  ;; Generator 2: Odd-parity XOR contradiction cycle embedded in 2-CNF (UNSAT)
  ;; Variables 0..2k form x_0 != x_1 != ... != x_{2k} != x_0 (odd cycle -> UNSAT)
  ;; --------------------------------------------------------------------------
  (func $gen_odd_cycle_unsat (type $builder_fn)
    (local $m i32)
    (local $ca (ref $i32_arr))
    (local $cb (ref $i32_arr))
    (local $odd_len i32)
    (local $i i32)
    (local $u i32)
    (local $v i32)
    (local $c i32)
    (local $rng i32)

    (local.set $odd_len (i32.sub (local.get 0) (i32.const 1))) ;; N is even -> N-1 is odd!
    (local.set $m (i32.mul (local.get 0) (i32.const 3)))
    (local.set $ca (array.new $i32_arr (i32.const 0) (local.get $m)))
    (local.set $cb (array.new $i32_arr (i32.const 0) (local.get $m)))
    (local.set $rng (i32.xor (local.get 1) (i32.const 0xDEAD3003)))
    (local.set $c (i32.const 0))

    ;; Odd cycle of XOR inequalities over 0 .. odd_len-1
    (local.set $i (i32.const 0))
    (block $bo
      (loop $lo
        (br_if $bo (i32.ge_u (local.get $i) (local.get $odd_len)))
        (local.set $u (local.get $i))
        (local.set $v (i32.rem_u (i32.add (local.get $i) (i32.const 1)) (local.get $odd_len)))
        (array.set $i32_arr (local.get $ca) (local.get $c) (i32.shl (local.get $u) (i32.const 1)))
        (array.set $i32_arr (local.get $cb) (local.get $c) (i32.shl (local.get $v) (i32.const 1)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (array.set $i32_arr (local.get $ca) (local.get $c) (i32.or (i32.shl (local.get $u) (i32.const 1)) (i32.const 1)))
        (array.set $i32_arr (local.get $cb) (local.get $c) (i32.or (i32.shl (local.get $v) (i32.const 1)) (i32.const 1)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lo)
      )
    )

    ;; Fill remaining clauses with random implications across all variables
    (block $bf
      (loop $lf
        (br_if $bf (i32.ge_u (local.get $c) (local.get $m)))
        (local.set $rng (call $lcg_next (local.get $rng)))
        (local.set $u (i32.rem_u (i32.shr_u (local.get $rng) (i32.const 8)) (local.get 0)))
        (local.set $rng (call $lcg_next (local.get $rng)))
        (local.set $v (i32.rem_u (i32.shr_u (local.get $rng) (i32.const 8)) (local.get 0)))
        (array.set $i32_arr (local.get $ca) (local.get $c)
          (i32.or (i32.shl (local.get $u) (i32.const 1)) (i32.and (local.get $rng) (i32.const 1))))
        (array.set $i32_arr (local.get $cb) (local.get $c)
          (i32.or (i32.shl (local.get $v) (i32.const 1)) (i32.and (i32.shr_u (local.get $rng) (i32.const 1)) (i32.const 1))))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $lf)
      )
    )

    (return_call $build_csr (local.get 0) (local.get $m) (local.get $ca) (local.get $cb))
  )

  ;; --------------------------------------------------------------------------
  ;; Generator 3: Deep implication ladder with SCC blocks & forced unit literals (SAT)
  ;; Variables grouped in 4-variable equivalence SCC blocks linked in a DAG chain
  ;; with a forced unit literal at the start of the chain.
  ;; --------------------------------------------------------------------------
  (func $gen_implication_ladder (type $builder_fn)
    (local $n i32)
    (local $m i32)
    (local $ca (ref $i32_arr))
    (local $cb (ref $i32_arr))
    (local $i i32)
    (local $c i32)
    (local $u i32)
    (local $v i32)
    (local $flip i32)

    (local.set $n (local.get 0))
    ;; Clauses: 1 unit clause + (N - 1) forward chain implications + N block-cycle implications + (N - 2) skip arcs
    (local.set $m (i32.sub (i32.mul (local.get $n) (i32.const 3)) (i32.const 2)))
    (local.set $ca (array.new $i32_arr (i32.const 0) (local.get $m)))
    (local.set $cb (array.new $i32_arr (i32.const 0) (local.get $m)))
    (local.set $c (i32.const 0))

    ;; Unit clause forcing x_0 = true: (x_0 \/ x_0)
    (array.set $i32_arr (local.get $ca) (i32.const 0) (i32.const 0))
    (array.set $i32_arr (local.get $cb) (i32.const 0) (i32.const 0))
    (local.set $c (i32.const 1))

    ;; Forward chain: for i = 0..N-2, x_i -> x_{i+1} i.e. (~x_i \/ x_{i+1})
    ;; All variables become forced to true (or alternating if sign-flipped consistently,
    ;; here use sign(i) = (i + seed) & 1 so literal L(i) = 2*i | sign(i) is true)
    (local.set $i (i32.const 0))
    (block $b1
      (loop $l1
        (br_if $b1 (i32.ge_u (local.get $i) (i32.sub (local.get $n) (i32.const 1))))
        (local.set $u (i32.or (i32.shl (local.get $i) (i32.const 1))
                              (i32.and (i32.add (local.get $i) (local.get 1)) (i32.const 1))))
        (local.set $v (i32.or (i32.shl (i32.add (local.get $i) (i32.const 1)) (i32.const 1))
                              (i32.and (i32.add (i32.add (local.get $i) (i32.const 1)) (local.get 1)) (i32.const 1))))
        ;; L(i) -> L(i+1)  <=>  (~L(i) \/ L(i+1))
        (array.set $i32_arr (local.get $ca) (local.get $c) (i32.xor (local.get $u) (i32.const 1)))
        (array.set $i32_arr (local.get $cb) (local.get $c) (local.get $v))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l1)
      )
    )
    ;; Fix unit clause at c=0 to force L(0) = true
    (local.set $flip (i32.and (local.get 1) (i32.const 1)))
    (array.set $i32_arr (local.get $ca) (i32.const 0) (local.get $flip))
    (array.set $i32_arr (local.get $cb) (i32.const 0) (local.get $flip))

    ;; Backward local SCC rings inside each 4-variable block: L(b+3) -> L(b), L(b+2) -> L(b+1), etc.
    (local.set $i (i32.const 0))
    (block $b2
      (loop $l2
        (br_if $b2 (i32.ge_u (local.get $i) (local.get $n)))
        ;; Map i to partner inside same 4-block: (i & ~3) | ((i + 3) & 3)
        (local.set $u (i32.or (i32.shl (local.get $i) (i32.const 1))
                              (i32.and (i32.add (local.get $i) (local.get 1)) (i32.const 1))))
        (local.set $v (i32.or (i32.and (local.get $i) (i32.const -4))
                              (i32.and (i32.add (local.get $i) (i32.const 3)) (i32.const 3))))
        (local.set $v (i32.or (i32.shl (local.get $v) (i32.const 1))
                              (i32.and (i32.add (local.get $v) (local.get 1)) (i32.const 1))))
        (array.set $i32_arr (local.get $ca) (local.get $c) (i32.xor (local.get $u) (i32.const 1)))
        (array.set $i32_arr (local.get $cb) (local.get $c) (local.get $v))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l2)
      )
    )

    ;; Skip-2 forward implications L(i) -> L(i+2) for i = 0..N-3
    (local.set $i (i32.const 0))
    (block $b3
      (loop $l3
        (br_if $b3 (i32.ge_u (local.get $i) (i32.sub (local.get $n) (i32.const 2))))
        (local.set $u (i32.or (i32.shl (local.get $i) (i32.const 1))
                              (i32.and (i32.add (local.get $i) (local.get 1)) (i32.const 1))))
        (local.set $v (i32.or (i32.shl (i32.add (local.get $i) (i32.const 2)) (i32.const 1))
                              (i32.and (i32.add (i32.add (local.get $i) (i32.const 2)) (local.get 1)) (i32.const 1))))
        (array.set $i32_arr (local.get $ca) (local.get $c) (i32.xor (local.get $u) (i32.const 1)))
        (array.set $i32_arr (local.get $cb) (local.get $c) (local.get $v))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l3)
      )
    )

    (return_call $build_csr (local.get $n) (local.get $m) (local.get $ca) (local.get $cb))
  )

  ;; --------------------------------------------------------------------------
  ;; Tail-call Tarjan SCC State Machine using Wasm 3.0 return_call_ref
  ;; --------------------------------------------------------------------------
  (func $dfs_enter (type $step_fn)
    (local $st (ref $tarjan_state))
    (local $sp i32)
    (local $u i32)
    (local $t i32)
    (local $ssp i32)

    (local.set $st (local.get 0))
    (local.set $sp (i32.sub (struct.get $tarjan_state $dfs_sp (local.get $st)) (i32.const 1)))
    (local.set $u (array.get $i32_arr (struct.get $tarjan_state $dfs_u (local.get $st)) (local.get $sp)))

    ;; timer += 1; disc[u] = low[u] = timer
    (local.set $t (i32.add (struct.get $tarjan_state $timer (local.get $st)) (i32.const 1)))
    (struct.set $tarjan_state $timer (local.get $st) (local.get $t))
    (array.set $i32_arr (struct.get $tarjan_state $disc (local.get $st)) (local.get $u) (local.get $t))
    (array.set $i32_arr (struct.get $tarjan_state $low (local.get $st)) (local.get $u) (local.get $t))

    ;; Push u onto SCC stack and mark on_stk[u] = 1
    (local.set $ssp (struct.get $tarjan_state $scc_sp (local.get $st)))
    (array.set $i32_arr (struct.get $tarjan_state $scc_stk (local.get $st)) (local.get $ssp) (local.get $u))
    (struct.set $tarjan_state $scc_sp (local.get $st) (i32.add (local.get $ssp) (i32.const 1)))
    (array.set $i32_arr (struct.get $tarjan_state $on_stk (local.get $st)) (local.get $u) (i32.const 1))

    (return_call_ref $step_fn (local.get $st) (ref.func $dfs_scan))
  )

  (func $dfs_scan (type $step_fn)
    (local $st (ref $tarjan_state))
    (local $g (ref $csr_graph))
    (local $head (ref $i32_arr))
    (local $to (ref $i32_arr))
    (local $disc (ref $i32_arr))
    (local $low (ref $i32_arr))
    (local $on_stk (ref $i32_arr))
    (local $sp i32)
    (local $u i32)
    (local $ei i32)
    (local $end i32)
    (local $w i32)
    (local $dw i32)
    (local $lu i32)
    (local $nsp i32)

    (local.set $st (local.get 0))
    (local.set $g (struct.get $tarjan_state $g (local.get $st)))
    (local.set $head (struct.get $csr_graph $head (local.get $g)))
    (local.set $to (struct.get $csr_graph $to (local.get $g)))
    (local.set $disc (struct.get $tarjan_state $disc (local.get $st)))
    (local.set $low (struct.get $tarjan_state $low (local.get $st)))
    (local.set $on_stk (struct.get $tarjan_state $on_stk (local.get $st)))

    (local.set $sp (i32.sub (struct.get $tarjan_state $dfs_sp (local.get $st)) (i32.const 1)))
    (local.set $u (array.get $i32_arr (struct.get $tarjan_state $dfs_u (local.get $st)) (local.get $sp)))
    (local.set $ei (array.get $i32_arr (struct.get $tarjan_state $dfs_ei (local.get $st)) (local.get $sp)))
    (local.set $end (array.get $i32_arr (local.get $head) (i32.add (local.get $u) (i32.const 1))))

    (block $done_edges
      (loop $edge_loop
        (br_if $done_edges (i32.ge_u (local.get $ei) (local.get $end)))
        (local.set $w (array.get $i32_arr (local.get $to) (local.get $ei)))
        (local.set $ei (i32.add (local.get $ei) (i32.const 1)))
        (local.set $dw (array.get $i32_arr (local.get $disc) (local.get $w)))

        (if (i32.eqz (local.get $dw))
          (then
            ;; Save resume edge index on current frame, push child frame (w, head[w])
            (array.set $i32_arr (struct.get $tarjan_state $dfs_ei (local.get $st)) (local.get $sp) (local.get $ei))
            (local.set $nsp (i32.add (local.get $sp) (i32.const 1)))
            (array.set $i32_arr (struct.get $tarjan_state $dfs_u (local.get $st)) (local.get $nsp) (local.get $w))
            (array.set $i32_arr (struct.get $tarjan_state $dfs_ei (local.get $st)) (local.get $nsp)
              (array.get $i32_arr (local.get $head) (local.get $w)))
            (struct.set $tarjan_state $dfs_sp (local.get $st) (i32.add (local.get $nsp) (i32.const 1)))
            (return_call_ref $step_fn (local.get $st) (ref.func $dfs_enter))
          )
        )

        ;; Back-edge to node currently on Tarjan SCC stack: low[u] = min(low[u], disc[w])
        (if (array.get $i32_arr (local.get $on_stk) (local.get $w))
          (then
            (local.set $lu (array.get $i32_arr (local.get $low) (local.get $u)))
            (if (i32.lt_u (local.get $dw) (local.get $lu))
              (then (array.set $i32_arr (local.get $low) (local.get $u) (local.get $dw)))
            )
          )
        )
        (br $edge_loop)
      )
    )

    ;; All outgoing edges of u exhausted -> finish u
    (return_call_ref $step_fn (local.get $st) (ref.func $dfs_finish))
  )

  (func $dfs_finish (type $step_fn)
    (local $st (ref $tarjan_state))
    (local $sp i32)
    (local $u i32)
    (local $du i32)
    (local $lu i32)
    (local $cid i32)
    (local $ssp i32)
    (local $x i32)
    (local $par i32)
    (local $lpar i32)

    (local.set $st (local.get 0))
    (local.set $sp (i32.sub (struct.get $tarjan_state $dfs_sp (local.get $st)) (i32.const 1)))
    (local.set $u (array.get $i32_arr (struct.get $tarjan_state $dfs_u (local.get $st)) (local.get $sp)))
    (local.set $du (array.get $i32_arr (struct.get $tarjan_state $disc (local.get $st)) (local.get $u)))
    (local.set $lu (array.get $i32_arr (struct.get $tarjan_state $low (local.get $st)) (local.get $u)))

    ;; If low[u] == disc[u], pop SCC rooted at u
    (if (i32.eq (local.get $lu) (local.get $du))
      (then
        (local.set $cid (struct.get $tarjan_state $comp_cnt (local.get $st)))
        (struct.set $tarjan_state $comp_cnt (local.get $st) (i32.add (local.get $cid) (i32.const 1)))
        (local.set $ssp (struct.get $tarjan_state $scc_sp (local.get $st)))
        (block $pop_done
          (loop $pop_loop
            (local.set $ssp (i32.sub (local.get $ssp) (i32.const 1)))
            (local.set $x (array.get $i32_arr (struct.get $tarjan_state $scc_stk (local.get $st)) (local.get $ssp)))
            (array.set $i32_arr (struct.get $tarjan_state $on_stk (local.get $st)) (local.get $x) (i32.const 0))
            (array.set $i32_arr (struct.get $tarjan_state $comp (local.get $st)) (local.get $x) (local.get $cid))
            (br_if $pop_done (i32.eq (local.get $x) (local.get $u)))
            (br $pop_loop)
          )
        )
        (struct.set $tarjan_state $scc_sp (local.get $st) (local.get $ssp))
      )
    )

    ;; Pop DFS frame
    (struct.set $tarjan_state $dfs_sp (local.get $st) (local.get $sp))
    (if (i32.gt_u (local.get $sp) (i32.const 0))
      (then
        ;; Propagate low[parent] = min(low[parent], low[u])
        (local.set $par (array.get $i32_arr (struct.get $tarjan_state $dfs_u (local.get $st))
                                             (i32.sub (local.get $sp) (i32.const 1))))
        (local.set $lpar (array.get $i32_arr (struct.get $tarjan_state $low (local.get $st)) (local.get $par)))
        (if (i32.lt_u (local.get $lu) (local.get $lpar))
          (then (array.set $i32_arr (struct.get $tarjan_state $low (local.get $st)) (local.get $par) (local.get $lu)))
        )
        (return_call_ref $step_fn (local.get $st) (ref.func $dfs_scan))
      )
    )

    (struct.get $tarjan_state $comp_cnt (local.get $st))
  )

  ;; --------------------------------------------------------------------------
  ;; Solve 2-SAT instance: run Tarjan SCC on all 2N literals, check SAT,
  ;; extract topological assignment, independently verify every 2-CNF clause,
  ;; and mix results into FNV-1a checksum.
  ;; --------------------------------------------------------------------------
  (func $solve_and_verify (param $g (ref $csr_graph)) (param $expect_sat i32) (param $h i64) (result i64)
    (local $n_vars i32)
    (local $n_lits i32)
    (local $n_clauses i32)
    (local $st (ref $tarjan_state))
    (local $comp (ref $i32_arr))
    (local $assign (ref $i32_arr))
    (local $head (ref $i32_arr))
    (local $ca (ref $i32_arr))
    (local $cb (ref $i32_arr))
    (local $i i32)
    (local $c_pos i32)
    (local $c_neg i32)
    (local $is_sat i32)
    (local $la i32)
    (local $lb i32)
    (local $va i32)
    (local $vb i32)
    (local $bit_word i64)

    (local.set $n_vars (struct.get $csr_graph $n_vars (local.get $g)))
    (local.set $n_lits (struct.get $csr_graph $n_lits (local.get $g)))
    (local.set $n_clauses (struct.get $csr_graph $n_clauses (local.get $g)))
    (local.set $head (struct.get $csr_graph $head (local.get $g)))
    (local.set $ca (struct.get $csr_graph $ca (local.get $g)))
    (local.set $cb (struct.get $csr_graph $cb (local.get $g)))

    (local.set $st
      (struct.new $tarjan_state
        (local.get $g)
        (array.new $i32_arr (i32.const 0) (local.get $n_lits))
        (array.new $i32_arr (i32.const 0) (local.get $n_lits))
        (array.new $i32_arr (i32.const 0) (local.get $n_lits))
        (array.new $i32_arr (i32.const 0) (local.get $n_lits))
        (array.new $i32_arr (i32.const -1) (local.get $n_lits))
        (array.new $i32_arr (i32.const 0) (local.get $n_lits))
        (array.new $i32_arr (i32.const 0) (local.get $n_lits))
        (i32.const 0)
        (i32.const 0)
        (i32.const 0)
        (i32.const 0)
      )
    )

    ;; Run Tarjan SCC from every unvisited literal 0 .. 2N-1
    (local.set $i (i32.const 0))
    (block $bt
      (loop $lt
        (br_if $bt (i32.ge_u (local.get $i) (local.get $n_lits)))
        (if (i32.eqz (array.get $i32_arr (struct.get $tarjan_state $disc (local.get $st)) (local.get $i)))
          (then
            (array.set $i32_arr (struct.get $tarjan_state $dfs_u (local.get $st)) (i32.const 0) (local.get $i))
            (array.set $i32_arr (struct.get $tarjan_state $dfs_ei (local.get $st)) (i32.const 0)
              (array.get $i32_arr (local.get $head) (local.get $i)))
            (struct.set $tarjan_state $dfs_sp (local.get $st) (i32.const 1))
            (drop (call_ref $step_fn (local.get $st) (ref.func $dfs_enter)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lt)
      )
    )

    ;; Check satisfiability and extract topological assignment:
    ;; Tarjan numbers SCCs in reverse topological order, so x_i = true iff comp[2*i] < comp[2*i+1].
    (local.set $comp (struct.get $tarjan_state $comp (local.get $st)))
    (local.set $assign (array.new $i32_arr (i32.const 0) (local.get $n_vars)))
    (local.set $is_sat (i32.const 1))

    (local.set $i (i32.const 0))
    (block $ba
      (loop $la_loop
        (br_if $ba (i32.ge_u (local.get $i) (local.get $n_vars)))
        (local.set $c_pos (array.get $i32_arr (local.get $comp) (i32.shl (local.get $i) (i32.const 1))))
        (local.set $c_neg (array.get $i32_arr (local.get $comp) (i32.or (i32.shl (local.get $i) (i32.const 1)) (i32.const 1))))
        (if (i32.eq (local.get $c_pos) (local.get $c_neg))
          (then
            (local.set $is_sat (i32.const 0))
            (br $ba)
          )
        )
        (array.set $i32_arr (local.get $assign) (local.get $i)
          (i32.lt_u (local.get $c_pos) (local.get $c_neg)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $la_loop)
      )
    )

    ;; Assert ground-truth SAT/UNSAT status
    (if (i32.ne (local.get $is_sat) (local.get $expect_sat))
      (then (unreachable))
    )

    ;; Mix SAT status and SCC count into hash
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $is_sat))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (struct.get $tarjan_state $comp_cnt (local.get $st)))))

    ;; If SAT, strictly verify EVERY single clause (a \/ b) evaluates to true and hash assignment bits
    (if (local.get $is_sat)
      (then
        (local.set $i (i32.const 0))
        (block $bv
          (loop $lv
            (br_if $bv (i32.ge_u (local.get $i) (local.get $n_clauses)))
            (local.set $la (array.get $i32_arr (local.get $ca) (local.get $i)))
            (local.set $lb (array.get $i32_arr (local.get $cb) (local.get $i)))
            (local.set $va (i32.xor (array.get $i32_arr (local.get $assign) (i32.shr_u (local.get $la) (i32.const 1)))
                                    (i32.and (local.get $la) (i32.const 1))))
            (local.set $vb (i32.xor (array.get $i32_arr (local.get $assign) (i32.shr_u (local.get $lb) (i32.const 1)))
                                    (i32.and (local.get $lb) (i32.const 1))))
            (if (i32.eqz (i32.or (local.get $va) (local.get $vb)))
              (then (unreachable))
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $lv)
          )
        )

        ;; Pack assignment bits in 64-bit chunks into hash
        (local.set $i (i32.const 0))
        (local.set $bit_word (i64.const 0))
        (block $bh
          (loop $lh
            (br_if $bh (i32.ge_u (local.get $i) (local.get $n_vars)))
            (local.set $bit_word
              (i64.or
                (i64.shl (local.get $bit_word) (i64.const 1))
                (i64.extend_i32_u (array.get $i32_arr (local.get $assign) (local.get $i)))
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (if (i32.eqz (i32.and (local.get $i) (i32.const 63)))
              (then
                (local.set $h (call $fnv_mix (local.get $h) (local.get $bit_word)))
                (local.set $bit_word (i64.const 0))
              )
            )
            (br $lh)
          )
        )
      )
    )

    (local.get $h)
  )

  ;; --------------------------------------------------------------------------
  ;; Tail-recursive suite runner over 16 instances (4 families x 4 sizes)
  ;; --------------------------------------------------------------------------
  (func $run_suite (param $idx i32) (param $h i64) (result i64)
    (local $fam i32)
    (local $sz_tier i32)
    (local $n_vars i32)
    (local $seed i32)
    (local $expect_sat i32)
    (local $builder (ref $builder_fn))
    (local $g (ref $csr_graph))
    (local $nh i64)

    (if (i32.ge_u (local.get $idx) (i32.const 16))
      (then (return (local.get $h)))
    )

    (local.set $fam (i32.and (local.get $idx) (i32.const 3)))
    (local.set $sz_tier (i32.shr_u (local.get $idx) (i32.const 2)))
    ;; N in {64, 128, 192, 256} (always multiple of 4 & even)
    (local.set $n_vars (i32.shl (i32.add (local.get $sz_tier) (i32.const 1)) (i32.const 6)))
    (local.set $seed (i32.add (i32.mul (local.get $idx) (i32.const 2654435761)) (i32.const 1337)))
    ;; Family 2 is odd-parity UNSAT; families 0, 1, 3 are guaranteed SAT
    (local.set $expect_sat (i32.ne (local.get $fam) (i32.const 2)))

    (local.set $builder (table.get $gen_tbl (local.get $fam)))
    (local.set $g (call_ref $builder_fn (local.get $n_vars) (local.get $seed) (local.get $builder)))
    (local.set $nh (call $solve_and_verify (local.get $g) (local.get $expect_sat) (local.get $h)))

    (return_call $run_suite (i32.add (local.get $idx) (i32.const 1)) (local.get $nh))
  )

  ;; Exported pure, idempotent benchmark entrypoint
  (func (export "benchmark") (result i64)
    (return_call $run_suite (i32.const 0) (i64.const -3750763034362895579))
  )
)
