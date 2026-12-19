(module
  (import "env" "memory" (memory $m0 1))

  (tag $tag_domain_wipeout (param i32))

  ;; Arc struct (16 bytes):
  ;;   +0: u32 xi
  ;;   +4: u32 xj
  ;;   +8: u32 op   (0=NEQ, 1=LT_OFFSET, 2=ABS_DIFF_NEQ, 3=NOT_OVERLAP)
  ;;  +12: u32 param
  ;;
  ;; State block (48 bytes at $ctx):
  ;;   +0:  u32 n_vars
  ;;   +4:  u32 n_arcs
  ;;   +8:  u32 doms_ptr     (n_vars * 8 bytes, i64 bitsets)
  ;;  +12:  u32 arcs_ptr     (n_arcs * 16 bytes)
  ;;  +16:  u32 rev_head_ptr (n_vars * 4 bytes: start index in rev_arcs for arcs ending at v)
  ;;  +20:  u32 rev_cnt_ptr  (n_vars * 4 bytes: count of incoming arcs for v)
  ;;  +24:  u32 rev_arcs_ptr (n_arcs * 4 bytes: arc indices)
  ;;  +28:  u32 queue_ptr    (ring buffer of u32 arc indices, cap = q_cap)
  ;;  +32:  u32 in_q_ptr     (n_arcs bytes: 0/1 dedup flag)
  ;;  +36:  u32 q_cap
  ;;  +40:  u32 revisions    (counter)
  ;;  +44:  u32 wipeouts     (counter)

  (func $arc_supported (param $vi i32) (param $dj i64) (param $op i32) (param $param i32) (result i32)
    (local $vj i32)
    (local $di_dur i32)
    (local $dj_dur i32)
    (local $diff i32)

    ;; op 0: NEQ (vi != vj) -> supported iff dj & ~(1 << vi) != 0
    (@metadata.code.branch_hint "\01")
    (if (i32.eqz (local.get $op))
      (then
        (return (i64.ne (i64.and (local.get $dj) (i64.xor (i64.const -1) (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $vi))))) (i64.const 0)))
      )
    )

    ;; Scan set bits of dj via ctz
    (block $done
      (loop $lp
        (br_if $done (i64.eqz (local.get $dj)))
        (local.set $vj (i32.wrap_i64 (i64.ctz (local.get $dj))))
        (local.set $dj (i64.and (local.get $dj) (i64.sub (local.get $dj) (i64.const 1))))

        ;; op 1: LT_OFFSET (vi + param <= vj)
        (if (i32.eq (local.get $op) (i32.const 1))
          (then
            (if (i32.le_s (i32.add (local.get $vi) (local.get $param)) (local.get $vj))
              (then (return (i32.const 1)))
            )
          )
        )

        ;; op 2: ABS_DIFF_NEQ (|vi - vj| != param)
        (if (i32.eq (local.get $op) (i32.const 2))
          (then
            (local.set $diff (i32.sub (local.get $vi) (local.get $vj)))
            (if (i32.lt_s (local.get $diff) (i32.const 0))
              (then (local.set $diff (i32.sub (i32.const 0) (local.get $diff))))
            )
            (if (i32.and (i32.ne (local.get $vi) (local.get $vj)) (i32.ne (local.get $diff) (local.get $param)))
              (then (return (i32.const 1)))
            )
          )
        )

        ;; op 3: NOT_OVERLAP (vi + d_i <= vj || vj + d_j <= vi)
        (if (i32.eq (local.get $op) (i32.const 3))
          (then
            (local.set $di_dur (i32.and (local.get $param) (i32.const 0xFFFF)))
            (local.set $dj_dur (i32.shr_u (local.get $param) (i32.const 16)))
            (if (i32.or
                  (i32.le_s (i32.add (local.get $vi) (local.get $di_dur)) (local.get $vj))
                  (i32.le_s (i32.add (local.get $vj) (local.get $dj_dur)) (local.get $vi)))
              (then (return (i32.const 1)))
            )
          )
        )

        (br $lp)
      )
    )
    (i32.const 0)
  )

  ;; Revise arc `arc_id`: returns 1 if domain of xi changed, 0 otherwise.
  ;; Throws $tag_domain_wipeout(xi) if domain of xi becomes empty!
  (func $revise_arc (param $ctx i32) (param $arc_id i32) (result i32)
    (local $doms i32)
    (local $arc i32)
    (local $xi i32)
    (local $xj i32)
    (local $op i32)
    (local $param i32)
    (local $di i64)
    (local $dj i64)
    (local $new_di i64)
    (local $rem i64)
    (local $v i32)
    (local $bit i64)

    (local.set $doms (i32.load (i32.add (local.get $ctx) (i32.const 8))))
    (local.set $arc (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 12))) (i32.mul (local.get $arc_id) (i32.const 16))))
    (local.set $xi (i32.load (local.get $arc)))
    (local.set $xj (i32.load (i32.add (local.get $arc) (i32.const 4))))
    (local.set $op (i32.load (i32.add (local.get $arc) (i32.const 8))))
    (local.set $param (i32.load (i32.add (local.get $arc) (i32.const 12))))

    (local.set $di (i64.load (i32.add (local.get $doms) (i32.shl (local.get $xi) (i32.const 3)))))
    (local.set $dj (i64.load (i32.add (local.get $doms) (i32.shl (local.get $xj) (i32.const 3)))))

    ;; Cold wipeout check if dj is already 0
    (@metadata.code.branch_hint "\00")
    (if (i64.eqz (local.get $dj))
      (then (throw $tag_domain_wipeout (local.get $xj)))
    )

    ;; Fast path: NEQ with singleton or multi-value dj
    (@metadata.code.branch_hint "\01")
    (if (i32.eqz (local.get $op))
      (then
        ;; If popcnt(dj) == 1, just clear that bit from di; otherwise all values in di are supported!
        (@metadata.code.branch_hint "\01")
        (if (i64.ne (i64.and (local.get $dj) (i64.sub (local.get $dj) (i64.const 1))) (i64.const 0))
          (then (return (i32.const 0)))
        )
        (local.set $new_di (i64.and (local.get $di) (i64.xor (i64.const -1) (local.get $dj))))
        (@metadata.code.branch_hint "\01")
        (if (i64.eq (local.get $new_di) (local.get $di))
          (then (return (i32.const 0)))
        )
        (@metadata.code.branch_hint "\00")
        (if (i64.eqz (local.get $new_di))
          (then (throw $tag_domain_wipeout (local.get $xi)))
        )
        (i64.store (i32.add (local.get $doms) (i32.shl (local.get $xi) (i32.const 3))) (local.get $new_di))
        (return (i32.const 1))
      )
    )

    ;; General arc revision
    (local.set $new_di (local.get $di))
    (local.set $rem (local.get $di))
    (block $done
      (loop $lp
        (br_if $done (i64.eqz (local.get $rem)))
        (local.set $v (i32.wrap_i64 (i64.ctz (local.get $rem))))
        (local.set $bit (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $v))))
        (local.set $rem (i64.xor (local.get $rem) (local.get $bit)))
        (@metadata.code.branch_hint "\00")
        (if (i32.eqz (call $arc_supported (local.get $v) (local.get $dj) (local.get $op) (local.get $param)))
          (then (local.set $new_di (i64.xor (local.get $new_di) (local.get $bit))))
        )
        (br $lp)
      )
    )

    (@metadata.code.branch_hint "\01")
    (if (i64.eq (local.get $new_di) (local.get $di))
      (then (return (i32.const 0)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i64.eqz (local.get $new_di))
      (then (throw $tag_domain_wipeout (local.get $xi)))
    )
    (i64.store (i32.add (local.get $doms) (i32.shl (local.get $xi) (i32.const 3))) (local.get $new_di))
    (i32.const 1)
  )

  ;; Run AC-3 propagation starting with either all arcs (seed_var < 0) or arcs pointing to seed_var.
  (func $ac3_propagate (param $ctx i32) (param $seed_var i32)
    (local $n_arcs i32)
    (local $q_ptr i32)
    (local $in_q i32)
    (local $q_cap i32)
    (local $head i32)
    (local $tail i32)
    (local $qlen i32)
    (local $i i32)
    (local $aid i32)
    (local $xi i32)
    (local $arcs i32)
    (local $r_start i32)
    (local $r_cnt i32)
    (local $r_arcs i32)
    (local $revs i32)

    (local.set $n_arcs (i32.load (i32.add (local.get $ctx) (i32.const 4))))
    (local.set $arcs (i32.load (i32.add (local.get $ctx) (i32.const 12))))
    (local.set $q_ptr (i32.load (i32.add (local.get $ctx) (i32.const 28))))
    (local.set $in_q (i32.load (i32.add (local.get $ctx) (i32.const 32))))
    (local.set $q_cap (i32.load (i32.add (local.get $ctx) (i32.const 36))))
    (local.set $revs (i32.load (i32.add (local.get $ctx) (i32.const 40))))

    (memory.fill (local.get $in_q) (i32.const 0) (local.get $n_arcs))
    (local.set $head (i32.const 0))
    (local.set $tail (i32.const 0))
    (local.set $qlen (i32.const 0))

    (if (i32.lt_s (local.get $seed_var) (i32.const 0))
      (then
        (local.set $i (i32.const 0))
        (block $sdone
          (loop $slp
            (br_if $sdone (i32.ge_u (local.get $i) (local.get $n_arcs)))
            (i32.store (i32.add (local.get $q_ptr) (i32.shl (local.get $tail) (i32.const 2))) (local.get $i))
            (i32.store8 (i32.add (local.get $in_q) (local.get $i)) (i32.const 1))
            (local.set $tail (i32.add (local.get $tail) (i32.const 1)))
            (local.set $qlen (i32.add (local.get $qlen) (i32.const 1)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $slp)
          )
        )
      )
      (else
        (local.set $r_start (i32.load (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 16))) (i32.shl (local.get $seed_var) (i32.const 2)))))
        (local.set $r_cnt (i32.load (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 20))) (i32.shl (local.get $seed_var) (i32.const 2)))))
        (local.set $r_arcs (i32.load (i32.add (local.get $ctx) (i32.const 24))))
        (local.set $i (i32.const 0))
        (block $rdone
          (loop $rlp
            (br_if $rdone (i32.ge_u (local.get $i) (local.get $r_cnt)))
            (local.set $aid (i32.load (i32.add (local.get $r_arcs) (i32.shl (i32.add (local.get $r_start) (local.get $i)) (i32.const 2)))))
            (i32.store (i32.add (local.get $q_ptr) (i32.shl (local.get $tail) (i32.const 2))) (local.get $aid))
            (i32.store8 (i32.add (local.get $in_q) (local.get $aid)) (i32.const 1))
            (local.set $tail (i32.add (local.get $tail) (i32.const 1)))
            (local.set $qlen (i32.add (local.get $qlen) (i32.const 1)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $rlp)
          )
        )
      )
    )

    (block $qdone
      (loop $qlp
        (@metadata.code.branch_hint "\00")
        (br_if $qdone (i32.eqz (local.get $qlen)))
        (local.set $aid (i32.load (i32.add (local.get $q_ptr) (i32.shl (local.get $head) (i32.const 2)))))
        (local.set $head (i32.rem_u (i32.add (local.get $head) (i32.const 1)) (local.get $q_cap)))
        (local.set $qlen (i32.sub (local.get $qlen) (i32.const 1)))
        (i32.store8 (i32.add (local.get $in_q) (local.get $aid)) (i32.const 0))

        (local.set $revs (i32.add (local.get $revs) (i32.const 1)))
        (@metadata.code.branch_hint "\00")
        (if (call $revise_arc (local.get $ctx) (local.get $aid))
          (then
            ;; xi changed: enqueue all incoming arcs (xk, xi)
            (local.set $xi (i32.load (i32.add (local.get $arcs) (i32.mul (local.get $aid) (i32.const 16)))))
            (local.set $r_start (i32.load (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 16))) (i32.shl (local.get $xi) (i32.const 2)))))
            (local.set $r_cnt (i32.load (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 20))) (i32.shl (local.get $xi) (i32.const 2)))))
            (local.set $r_arcs (i32.load (i32.add (local.get $ctx) (i32.const 24))))
            (local.set $i (i32.const 0))
            (block $pdone
              (loop $plp
                (br_if $pdone (i32.ge_u (local.get $i) (local.get $r_cnt)))
                (local.set $aid (i32.load (i32.add (local.get $r_arcs) (i32.shl (i32.add (local.get $r_start) (local.get $i)) (i32.const 2)))))
                (@metadata.code.branch_hint "\01")
                (if (i32.eqz (i32.load8_u (i32.add (local.get $in_q) (local.get $aid))))
                  (then
                    (i32.store8 (i32.add (local.get $in_q) (local.get $aid)) (i32.const 1))
                    (i32.store (i32.add (local.get $q_ptr) (i32.shl (local.get $tail) (i32.const 2))) (local.get $aid))
                    (local.set $tail (i32.rem_u (i32.add (local.get $tail) (i32.const 1)) (local.get $q_cap)))
                    (local.set $qlen (i32.add (local.get $qlen) (i32.const 1)))
                  )
                )
                (local.set $i (i32.add (local.get $i) (i32.const 1)))
                (br $plp)
              )
            )
          )
        )
        (br $qlp)
      )
    )

    (i32.store (i32.add (local.get $ctx) (i32.const 40)) (local.get $revs))
  )

  ;; Recursive MAC (Maintaining Arc Consistency) solver with MRV and Wasm3 try_table wipeout catch
  (func $mac_search (param $ctx i32) (param $save_base i32) (param $depth i32) (result i32)
    (local $n_vars i32)
    (local $doms i32)
    (local $i i32)
    (local $best_var i32)
    (local $best_cnt i32)
    (local $d i64)
    (local $cnt i32)
    (local $rem i64)
    (local $v i32)
    (local $bit i64)
    (local $snap i32)
    (local $dom_bytes i32)

    (local.set $n_vars (i32.load (local.get $ctx)))
    (local.set $doms (i32.load (i32.add (local.get $ctx) (i32.const 8))))
    (local.set $dom_bytes (i32.shl (local.get $n_vars) (i32.const 3)))
    (local.set $snap (i32.add (local.get $save_base) (i32.mul (local.get $depth) (local.get $dom_bytes))))

    ;; Find unassigned variable with Minimum Remaining Values (MRV)
    (local.set $best_var (i32.const -1))
    (local.set $best_cnt (i32.const 999))
    (local.set $i (i32.const 0))
    (block $scan_done
      (loop $scan_lp
        (br_if $scan_done (i32.ge_u (local.get $i) (local.get $n_vars)))
        (local.set $d (i64.load (i32.add (local.get $doms) (i32.shl (local.get $i) (i32.const 3)))))
        (local.set $cnt (i32.wrap_i64 (i64.popcnt (local.get $d))))
        (@metadata.code.branch_hint "\00")
        (if (i32.eqz (local.get $cnt))
          (then (return (i32.const 0)))
        )
        (if (i32.and (i32.gt_s (local.get $cnt) (i32.const 1)) (i32.lt_s (local.get $cnt) (local.get $best_cnt)))
          (then
            (local.set $best_cnt (local.get $cnt))
            (local.set $best_var (local.get $i))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $scan_lp)
      )
    )

    ;; All domains are singletons -> solved!
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $best_var) (i32.const 0))
      (then (return (i32.const 1)))
    )

    ;; Save domain snapshot
    (memory.copy (local.get $snap) (local.get $doms) (local.get $dom_bytes))
    (local.set $rem (i64.load (i32.add (local.get $doms) (i32.shl (local.get $best_var) (i32.const 3)))))

    (block $try_done
      (loop $try_lp
        (br_if $try_done (i64.eqz (local.get $rem)))
        (local.set $v (i32.wrap_i64 (i64.ctz (local.get $rem))))
        (local.set $bit (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $v))))
        (local.set $rem (i64.xor (local.get $rem) (local.get $bit)))

        ;; Assign best_var = v
        (i64.store (i32.add (local.get $doms) (i32.shl (local.get $best_var) (i32.const 3))) (local.get $bit))

        (block $after_catch
          (block $on_wipeout (result i32)
            (try_table (catch $tag_domain_wipeout $on_wipeout)
              (call $ac3_propagate (local.get $ctx) (local.get $best_var))
            )
            (if (call $mac_search (local.get $ctx) (local.get $save_base) (i32.add (local.get $depth) (i32.const 1)))
              (then (return (i32.const 1)))
            )
            (br $after_catch)
          )
          ;; Caught $tag_domain_wipeout: count wipeout & restore domains
          (drop)
          (i32.store (i32.add (local.get $ctx) (i32.const 44))
            (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 44))) (i32.const 1)))
        )

        ;; Restore domain snapshot before trying next value
        (memory.copy (local.get $doms) (local.get $snap) (local.get $dom_bytes))
        (br $try_lp)
      )
    )
    (i32.const 0)
  )

  (func (export "csp_mac_solve_v3") (param $ctx i32) (param $save_base i32) (result i32)
    (block $on_wipeout (result i32)
      (try_table (catch $tag_domain_wipeout $on_wipeout)
        (call $ac3_propagate (local.get $ctx) (i32.const -1))
      )
      (return (call $mac_search (local.get $ctx) (local.get $save_base) (i32.const 0)))
    )
    (drop)
    (i32.store (i32.add (local.get $ctx) (i32.const 44))
      (i32.add (i32.load (i32.add (local.get $ctx) (i32.const 44))) (i32.const 1)))
    (i32.const 0)
  )
)
