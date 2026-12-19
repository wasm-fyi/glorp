(module
  (import "env" "memory" (memory $mem 1))

  ;; WasmGC heap types for the Spineless Tagless G-machine (STG)
  (rec
    (type $HeapObj (sub (struct (field $kind i32))))
    (type $ObjArr (array (mut (ref null $HeapObj))))
    ;; kind 1: unboxed/boxed Int WHNF
    (type $IntObj (sub $HeapObj (struct (field $kind i32) (field $val i32))))
    ;; kind 2: Constructor WHNF (e.g., Nil=0, Cons=1, Pair=2, Leaf=3, Branch=4, Blackhole=99)
    (type $ConObj (sub $HeapObj (struct (field $kind i32) (field $con_tag i32) (field $fields (ref $ObjArr)))))
    ;; kind 3: Lazy Thunk (state: 0=UNEVAL, 1=BLACKHOLE, 2=IND)
    (type $ThkObj (sub $HeapObj (struct
      (field $kind i32)
      (field $code_id i32)
      (field $env (ref $ObjArr))
      (field $state (mut i32))
      (field $ind (mut (ref null $HeapObj)))
    )))
    ;; kind 4: Function closure
    (type $FunObj (sub $HeapObj (struct
      (field $kind i32)
      (field $code_id i32)
      (field $arity i32)
      (field $env (ref $ObjArr))
    )))
    ;; kind 5: Partial Application (PAP)
    (type $PapObj (sub $HeapObj (struct
      (field $kind i32)
      (field $fun (ref $FunObj))
      (field $args (ref $ObjArr))
    )))
    ;; STG Continuation / Update / Apply Frame
    ;; tag: 0 = UpdateFrame (upd_thk), 1 = CaseFrame (code_id, env, locals), 2 = ApplyFrame (extra args)
    (type $ContFrame (struct
      (field $tag i32)
      (field $code_id i32)
      (field $env (ref $ObjArr))
      (field $locals (ref $ObjArr))
      (field $upd_thk (ref null $ThkObj))
      (field $extra_args (ref null $ObjArr))
      (field $next (ref null $ContFrame))
    ))
  )

  ;; Typed function references for STG continuation & code entry
  (type $enter_fn_t (func (param (ref $HeapObj)) (param (ref null $ContFrame)) (result (ref $HeapObj))))
  (type $ret_fn_t (func (param (ref $HeapObj)) (param (ref null $ContFrame)) (result (ref $HeapObj))))
  (type $exec_fn_t (func (param i32) (param (ref $ObjArr)) (param (ref $ObjArr)) (param (ref null $ContFrame)) (result (ref $HeapObj))))

  (table $rt_enter 2 (ref null $enter_fn_t))
  (table $rt_ret 2 (ref null $ret_fn_t))
  (table $rt_exec 2 (ref null $exec_fn_t))

  ;; Base pointers in linear memory set at start of stg_gc_eval
  (global $prog_ptr (mut i32) (i32.const 0))
  (global $stats_ptr (mut i32) (i32.const 0))
  (global $empty_arr (mut (ref null $ObjArr)) (ref.null $ObjArr))

  ;; Telemetry helper: stats_ptr[slot * 4] += 1
  ;; 0: thunks_created, 1: thunks_entered, 2: blackholes_pushed, 3: updates_performed,
  ;; 4: indirection_hits, 5: blackhole_cycles, 6: paps_created, 7: paps_saturated,
  ;; 8: tail_entries, 9: gc_allocs
  (func $bump_stat (param $slot i32)
    (local $addr i32)
    (local.set $addr (i32.add (global.get $stats_ptr) (i32.shl (local.get $slot) (i32.const 2))))
    (i32.store (local.get $addr) (i32.add (i32.load (local.get $addr)) (i32.const 1)))
  )

  (func $rd_i32 (param $byte_off i32) (result i32)
    (i32.load (i32.add (global.get $prog_ptr) (local.get $byte_off)))
  )

  ;; Block descriptor at prog_ptr + 12 + block_id * 20:
  ;; +0: code_off, +4: num_words, +8: arity, +12: n_env, +16: n_locals
  (func $blk_desc (param $block_id i32) (result i32)
    (i32.add
      (i32.add (global.get $prog_ptr) (i32.const 12))
      (i32.mul (local.get $block_id) (i32.const 20))
    )
  )

  ;; Resolve var-ref (bit 16 set => env[idx], else local[idx])
  (func $resolve_ref (param $vref i32) (param $env (ref $ObjArr)) (param $locals (ref $ObjArr)) (result (ref $HeapObj))
    (if (result (ref $HeapObj)) (i32.and (local.get $vref) (i32.const 0x10000))
      (then
        (ref.as_non_null (array.get $ObjArr (local.get $env) (i32.and (local.get $vref) (i32.const 0xffff))))
      )
      (else
        (ref.as_non_null (array.get $ObjArr (local.get $locals) (i32.and (local.get $vref) (i32.const 0xffff))))
      )
    )
  )

  ;; Read n_items var-refs starting at byte_cursor and allocate a GC $ObjArr
  (func $read_ref_array (param $cursor i32) (param $n i32) (param $env (ref $ObjArr)) (param $locals (ref $ObjArr)) (result (ref $ObjArr))
    (local $arr (ref $ObjArr))
    (local $i i32)
    (local $vref i32)
    (if (i32.eq (local.get $n) (i32.const 0))
      (then (return (ref.as_non_null (global.get $empty_arr))))
    )
    (local.set $arr (array.new $ObjArr (ref.null $HeapObj) (local.get $n)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $vref (call $rd_i32 (i32.add (local.get $cursor) (i32.shl (local.get $i) (i32.const 2)))))
        (if (i32.ge_s (local.get $vref) (i32.const 0))
          (then
            (array.set $ObjArr (local.get $arr) (local.get $i)
              (call $resolve_ref (local.get $vref) (local.get $env) (local.get $locals)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $arr)
  )

  (func $extract_int (param $obj (ref $HeapObj)) (result i32)
    (block $not_int (result (ref $HeapObj))
      (return
        (struct.get $IntObj $val
          (br_on_cast_fail $not_int (ref $HeapObj) (ref $IntObj) (local.get $obj))
        )
      )
    )
    (drop)
    (i32.const 0)
  )

  ;; Enter any heap object via WasmGC cast dispatch & tail-call continuation
  (func $enter_obj (type $enter_fn_t) (param $obj (ref $HeapObj)) (param $cont (ref null $ContFrame)) (result (ref $HeapObj))
    (local $thk (ref $ThkObj))
    (local $state i32)
    (local $desc i32)
    (local $n_locals i32)
    (local $new_locals (ref $ObjArr))
    (local $upd_frame (ref $ContFrame))
    (local $bh_con (ref $ConObj))

    (call $bump_stat (i32.const 8)) ;; tail_entries

    (block $not_thk (result (ref $HeapObj))
      (local.set $thk (br_on_cast_fail $not_thk (ref $HeapObj) (ref $ThkObj) (local.get $obj)))
      (call $bump_stat (i32.const 1)) ;; thunks_entered
      (local.set $state (struct.get $ThkObj $state (local.get $thk)))

      ;; state == 2: IND -> forward directly via tail call!
      (if (i32.eq (local.get $state) (i32.const 2))
        (then
          (call $bump_stat (i32.const 4)) ;; indirection_hits
          (return_call_ref $enter_fn_t
            (ref.as_non_null (struct.get $ThkObj $ind (local.get $thk)))
            (local.get $cont)
            (ref.as_non_null (table.get $rt_enter (i32.const 0)))
          )
        )
      )

      ;; state == 1: BLACKHOLE -> cycle detected!
      (if (i32.eq (local.get $state) (i32.const 1))
        (then
          (call $bump_stat (i32.const 5)) ;; blackhole_cycles
          (local.set $bh_con
            (struct.new $ConObj (i32.const 2) (i32.const 99) (ref.as_non_null (global.get $empty_arr)))
          )
          (return_call_ref $ret_fn_t
            (local.get $bh_con)
            (local.get $cont)
            (ref.as_non_null (table.get $rt_ret (i32.const 0)))
          )
        )
      )

      ;; state == 0: UNEVAL -> blackhole in place, push UpdateFrame, tail-enter thunk code!
      (struct.set $ThkObj $state (local.get $thk) (i32.const 1))
      (call $bump_stat (i32.const 2)) ;; blackholes_pushed
      (local.set $upd_frame
        (struct.new $ContFrame
          (i32.const 0)
          (i32.const 0)
          (ref.as_non_null (global.get $empty_arr))
          (ref.as_non_null (global.get $empty_arr))
          (local.get $thk)
          (ref.null $ObjArr)
          (local.get $cont)
        )
      )
      (local.set $desc (call $blk_desc (struct.get $ThkObj $code_id (local.get $thk))))
      (local.set $n_locals (i32.load (i32.add (local.get $desc) (i32.const 16))))
      (local.set $new_locals (array.new $ObjArr (ref.null $HeapObj) (local.get $n_locals)))
      (return_call_ref $exec_fn_t
        (struct.get $ThkObj $code_id (local.get $thk))
        (struct.get $ThkObj $env (local.get $thk))
        (local.get $new_locals)
        (local.get $upd_frame)
        (ref.as_non_null (table.get $rt_exec (i32.const 0)))
      )
    )
    ;; Already in WHNF (IntObj, ConObj, FunObj, PapObj)
    (return_call_ref $ret_fn_t
      (local.get $obj)
      (local.get $cont)
      (ref.as_non_null (table.get $rt_ret (i32.const 0)))
    )
  )

  ;; Apply a FunObj, PapObj, or unevaluated ThkObj to args
  (func $apply_obj (param $fn_obj (ref $HeapObj)) (param $args (ref $ObjArr)) (param $cont (ref null $ContFrame)) (result (ref $HeapObj))
    (local $thk (ref $ThkObj))
    (local $fun (ref $FunObj))
    (local $pap (ref $PapObj))
    (local $arity i32)
    (local $n_args i32)
    (local $pap_len i32)
    (local $comb (ref $ObjArr))
    (local $desc i32)
    (local $n_locals i32)
    (local $locals (ref $ObjArr))
    (local $i i32)
    (local $rem i32)
    (local $extra (ref $ObjArr))
    (local $app_frame (ref $ContFrame))
    (local $new_pap (ref $PapObj))
    (local $apply_cont (ref $ContFrame))

    ;; If fn_obj is a ThkObj, force it first with an ApplyFrame (tag=2)
    (block $not_thk (result (ref $HeapObj))
      (local.set $thk (br_on_cast_fail $not_thk (ref $HeapObj) (ref $ThkObj) (local.get $fn_obj)))
      (local.set $apply_cont
        (struct.new $ContFrame
          (i32.const 2)
          (i32.const 0)
          (ref.as_non_null (global.get $empty_arr))
          (ref.as_non_null (global.get $empty_arr))
          (ref.null $ThkObj)
          (local.get $args)
          (local.get $cont)
        )
      )
      (return_call_ref $enter_fn_t
        (local.get $thk)
        (local.get $apply_cont)
        (ref.as_non_null (table.get $rt_enter (i32.const 0)))
      )
    )
    (drop)

    ;; If fn_obj is a PapObj, prepend pap.args and tail-call apply_obj on pap.fun
    (block $not_pap (result (ref $HeapObj))
      (local.set $pap (br_on_cast_fail $not_pap (ref $HeapObj) (ref $PapObj) (local.get $fn_obj)))
      (call $bump_stat (i32.const 7)) ;; paps_saturated
      (local.set $pap_len (array.len (struct.get $PapObj $args (local.get $pap))))
      (local.set $n_args (array.len (local.get $args)))
      (local.set $comb (array.new $ObjArr (ref.null $HeapObj) (i32.add (local.get $pap_len) (local.get $n_args))))
      (local.set $i (i32.const 0))
      (block $d1
        (loop $l1
          (br_if $d1 (i32.ge_u (local.get $i) (local.get $pap_len)))
          (array.set $ObjArr (local.get $comb) (local.get $i)
            (array.get $ObjArr (struct.get $PapObj $args (local.get $pap)) (local.get $i)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $l1)
        )
      )
      (local.set $i (i32.const 0))
      (block $d2
        (loop $l2
          (br_if $d2 (i32.ge_u (local.get $i) (local.get $n_args)))
          (array.set $ObjArr (local.get $comb) (i32.add (local.get $pap_len) (local.get $i))
            (array.get $ObjArr (local.get $args) (local.get $i)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $l2)
        )
      )
      (return_call $apply_obj
        (struct.get $PapObj $fun (local.get $pap))
        (local.get $comb)
        (local.get $cont)
      )
    )
    (drop)

    ;; Must be FunObj
    (block $not_fun (result (ref $HeapObj))
      (local.set $fun (br_on_cast_fail $not_fun (ref $HeapObj) (ref $FunObj) (local.get $fn_obj)))
      (local.set $arity (struct.get $FunObj $arity (local.get $fun)))
      (local.set $n_args (array.len (local.get $args)))

      ;; Under-saturated -> allocate PapObj and return WHNF
      (if (i32.lt_u (local.get $n_args) (local.get $arity))
        (then
          (call $bump_stat (i32.const 6)) ;; paps_created
          (call $bump_stat (i32.const 9)) ;; gc_allocs
          (local.set $new_pap (struct.new $PapObj (i32.const 5) (local.get $fun) (local.get $args)))
          (return_call_ref $ret_fn_t
            (local.get $new_pap)
            (local.get $cont)
            (ref.as_non_null (table.get $rt_ret (i32.const 0)))
          )
        )
      )

      ;; Exact or over-saturated
      (local.set $desc (call $blk_desc (struct.get $FunObj $code_id (local.get $fun))))
      (local.set $n_locals (i32.load (i32.add (local.get $desc) (i32.const 16))))
      (local.set $locals (array.new $ObjArr (ref.null $HeapObj) (local.get $n_locals)))
      (local.set $i (i32.const 0))
      (block $d3
        (loop $l3
          (br_if $d3 (i32.ge_u (local.get $i) (local.get $arity)))
          (array.set $ObjArr (local.get $locals) (local.get $i)
            (array.get $ObjArr (local.get $args) (local.get $i)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $l3)
        )
      )

      (if (i32.gt_u (local.get $n_args) (local.get $arity))
        (then
          (local.set $rem (i32.sub (local.get $n_args) (local.get $arity)))
          (local.set $extra (array.new $ObjArr (ref.null $HeapObj) (local.get $rem)))
          (local.set $i (i32.const 0))
          (block $d4
            (loop $l4
              (br_if $d4 (i32.ge_u (local.get $i) (local.get $rem)))
              (array.set $ObjArr (local.get $extra) (local.get $i)
                (array.get $ObjArr (local.get $args) (i32.add (local.get $arity) (local.get $i))))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (br $l4)
            )
          )
          (local.set $cont
            (struct.new $ContFrame
              (i32.const 2)
              (i32.const 0)
              (ref.as_non_null (global.get $empty_arr))
              (ref.as_non_null (global.get $empty_arr))
              (ref.null $ThkObj)
              (local.get $extra)
              (local.get $cont)
            )
          )
        )
      )

      (return_call_ref $exec_fn_t
        (struct.get $FunObj $code_id (local.get $fun))
        (struct.get $FunObj $env (local.get $fun))
        (local.get $locals)
        (local.get $cont)
        (ref.as_non_null (table.get $rt_exec (i32.const 0)))
      )
    )
    (drop)
    (return_call_ref $ret_fn_t
      (local.get $fn_obj)
      (local.get $cont)
      (ref.as_non_null (table.get $rt_ret (i32.const 0)))
    )
  )

  ;; Return WHNF value to continuation stack (UpdateFrame, CaseFrame, ApplyFrame, or halt)
  (func $return_whnf (type $ret_fn_t) (param $whnf (ref $HeapObj)) (param $cont (ref null $ContFrame)) (result (ref $HeapObj))
    (local $frame (ref $ContFrame))
    (local $tag i32)
    (local $thk (ref $ThkObj))
    (local $locals (ref $ObjArr))

    (if (ref.is_null (local.get $cont))
      (then (return (local.get $whnf)))
    )
    (local.set $frame (ref.as_non_null (local.get $cont)))
    (local.set $tag (struct.get $ContFrame $tag (local.get $frame)))

    ;; UpdateFrame (tag == 0): overwrite blackholed thunk with IND -> $whnf
    (if (i32.eq (local.get $tag) (i32.const 0))
      (then
        (local.set $thk (ref.as_non_null (struct.get $ContFrame $upd_thk (local.get $frame))))
        (struct.set $ThkObj $ind (local.get $thk) (local.get $whnf))
        (struct.set $ThkObj $state (local.get $thk) (i32.const 2))
        (call $bump_stat (i32.const 3)) ;; updates_performed
        (return_call_ref $ret_fn_t
          (local.get $whnf)
          (struct.get $ContFrame $next (local.get $frame))
          (ref.as_non_null (table.get $rt_ret (i32.const 0)))
        )
      )
    )

    ;; ApplyFrame (tag == 2): apply WHNF function to deferred extra_args
    (if (i32.eq (local.get $tag) (i32.const 2))
      (then
        (return_call $apply_obj
          (local.get $whnf)
          (ref.as_non_null (struct.get $ContFrame $extra_args (local.get $frame)))
          (struct.get $ContFrame $next (local.get $frame))
        )
      )
    )

    ;; CaseFrame (tag == 1): store WHNF in local[0] and tail-enter case continuation block
    (local.set $locals (struct.get $ContFrame $locals (local.get $frame)))
    (array.set $ObjArr (local.get $locals) (i32.const 0) (local.get $whnf))
    (return_call_ref $exec_fn_t
      (struct.get $ContFrame $code_id (local.get $frame))
      (struct.get $ContFrame $env (local.get $frame))
      (local.get $locals)
      (struct.get $ContFrame $next (local.get $frame))
      (ref.as_non_null (table.get $rt_exec (i32.const 0)))
    )
  )

  ;; Execute flat STG bytecode block
  ;; Opcodes:
  ;;   0: ALLOC_INT   dst, imm                   (3 words)
  ;;   1: ALLOC_CON   dst, con_tag, n, args[n]   (4+n words)
  ;;   2: ALLOC_THK   dst, code_id, n_env, refs  (4+n_env words)
  ;;   3: ALLOC_FUN   dst, code_id, arity, n_env, refs (5+n_env words)
  ;;   4: PATCH_THK   thk_loc, env_idx, src_ref  (4 words)
  ;;   5: PATCH_FUN   fun_loc, env_idx, src_ref  (4 words)
  ;;   6: PRIM_BIN    dst, op, lhs_ref, rhs_ref  (5 words)
  ;;   7: UNPACK_CON  con_ref, field_idx, dst    (4 words)
  ;;   8: COPY_REF    dst, src_ref               (3 words)
  ;;   9: RETURN_VAL  src_ref                    (2 words, tail)
  ;;  10: ENTER       src_ref                    (2 words, tail)
  ;;  11: TAIL_APP    fn_ref, n_args, args[n]    (3+n words, tail)
  ;;  12: CASE        scrut_ref, cont_id, n_env, refs (4+n_env words, tail)
  ;;  13: CASE_DISP   scrut_loc, def_id, n_alts, (tag, alt_id)*n_alts (tail)
  (func $exec_code (type $exec_fn_t) (param $block_id i32) (param $env (ref $ObjArr)) (param $locals (ref $ObjArr)) (param $cont (ref null $ContFrame)) (result (ref $HeapObj))
    (local $desc i32)
    (local $cursor i32)
    (local $op i32)
    (local $a0 i32)
    (local $a1 i32)
    (local $a2 i32)
    (local $a3 i32)
    (local $lhs i32)
    (local $rhs i32)
    (local $res i32)
    (local $tmp_arr (ref $ObjArr))
    (local $thk (ref $ThkObj))
    (local $fun (ref $FunObj))
    (local $con (ref $ConObj))
    (local $obj (ref $HeapObj))
    (local $case_locals (ref $ObjArr))
    (local $case_frame (ref $ContFrame))
    (local $scrut_tag i32)
    (local $i i32)
    (local $alt_id i32)
    (local $new_locals (ref $ObjArr))

    (local.set $desc (call $blk_desc (local.get $block_id)))
    (local.set $cursor (i32.load (local.get $desc)))

    (loop $step
      (local.set $op (call $rd_i32 (local.get $cursor)))
      (local.set $a0 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 4))))

      ;; 0: ALLOC_INT(dst, imm)
      (if (i32.eq (local.get $op) (i32.const 0))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (call $bump_stat (i32.const 9))
          (array.set $ObjArr (local.get $locals) (local.get $a0)
            (struct.new $IntObj (i32.const 1) (local.get $a1)))
          (local.set $cursor (i32.add (local.get $cursor) (i32.const 12)))
          (br $step)
        )
      )

      ;; 1: ALLOC_CON(dst, con_tag, n_fields, refs...)
      (if (i32.eq (local.get $op) (i32.const 1))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (local.set $a2 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 12))))
          (local.set $tmp_arr
            (call $read_ref_array (i32.add (local.get $cursor) (i32.const 16)) (local.get $a2) (local.get $env) (local.get $locals)))
          (call $bump_stat (i32.const 9))
          (array.set $ObjArr (local.get $locals) (local.get $a0)
            (struct.new $ConObj (i32.const 2) (local.get $a1) (local.get $tmp_arr)))
          (local.set $cursor (i32.add (local.get $cursor) (i32.add (i32.const 16) (i32.shl (local.get $a2) (i32.const 2)))))
          (br $step)
        )
      )

      ;; 2: ALLOC_THK(dst, code_id, n_env, refs...)
      (if (i32.eq (local.get $op) (i32.const 2))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (local.set $a2 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 12))))
          (local.set $tmp_arr
            (call $read_ref_array (i32.add (local.get $cursor) (i32.const 16)) (local.get $a2) (local.get $env) (local.get $locals)))
          (call $bump_stat (i32.const 0)) ;; thunks_created
          (call $bump_stat (i32.const 9)) ;; gc_allocs
          (array.set $ObjArr (local.get $locals) (local.get $a0)
            (struct.new $ThkObj (i32.const 3) (local.get $a1) (local.get $tmp_arr) (i32.const 0) (ref.null $HeapObj)))
          (local.set $cursor (i32.add (local.get $cursor) (i32.add (i32.const 16) (i32.shl (local.get $a2) (i32.const 2)))))
          (br $step)
        )
      )

      ;; 3: ALLOC_FUN(dst, code_id, arity, n_env, refs...)
      (if (i32.eq (local.get $op) (i32.const 3))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (local.set $a2 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 12))))
          (local.set $a3 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 16))))
          (local.set $tmp_arr
            (call $read_ref_array (i32.add (local.get $cursor) (i32.const 20)) (local.get $a3) (local.get $env) (local.get $locals)))
          (call $bump_stat (i32.const 9))
          (array.set $ObjArr (local.get $locals) (local.get $a0)
            (struct.new $FunObj (i32.const 4) (local.get $a1) (local.get $a2) (local.get $tmp_arr)))
          (local.set $cursor (i32.add (local.get $cursor) (i32.add (i32.const 20) (i32.shl (local.get $a3) (i32.const 2)))))
          (br $step)
        )
      )

      ;; 4: PATCH_THK(thk_loc, env_idx, src_ref)
      (if (i32.eq (local.get $op) (i32.const 4))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (local.set $a2 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 12))))
          (local.set $obj (ref.as_non_null (array.get $ObjArr (local.get $locals) (local.get $a0))))
          (block $pt_done (result (ref $HeapObj))
            (local.set $thk (br_on_cast_fail $pt_done (ref $HeapObj) (ref $ThkObj) (local.get $obj)))
            (array.set $ObjArr (struct.get $ThkObj $env (local.get $thk)) (local.get $a1)
              (call $resolve_ref (local.get $a2) (local.get $env) (local.get $locals)))
            (local.get $obj)
          )
          (drop)
          (local.set $cursor (i32.add (local.get $cursor) (i32.const 16)))
          (br $step)
        )
      )

      ;; 5: PATCH_FUN(fun_loc, env_idx, src_ref)
      (if (i32.eq (local.get $op) (i32.const 5))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (local.set $a2 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 12))))
          (local.set $obj (ref.as_non_null (array.get $ObjArr (local.get $locals) (local.get $a0))))
          (block $pf_done (result (ref $HeapObj))
            (local.set $fun (br_on_cast_fail $pf_done (ref $HeapObj) (ref $FunObj) (local.get $obj)))
            (array.set $ObjArr (struct.get $FunObj $env (local.get $fun)) (local.get $a1)
              (call $resolve_ref (local.get $a2) (local.get $env) (local.get $locals)))
            (local.get $obj)
          )
          (drop)
          (local.set $cursor (i32.add (local.get $cursor) (i32.const 16)))
          (br $step)
        )
      )

      ;; 6: PRIM_BIN(dst, prim_op, lhs_ref, rhs_ref)
      ;; prim_op: 0=add, 1=sub, 2=mul, 3=div, 4=mod, 5=eq, 6=lt, 7=le, 8=xor
      (if (i32.eq (local.get $op) (i32.const 6))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (local.set $a2 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 12))))
          (local.set $a3 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 16))))
          (local.set $lhs (call $extract_int (call $resolve_ref (local.get $a2) (local.get $env) (local.get $locals))))
          (local.set $rhs (call $extract_int (call $resolve_ref (local.get $a3) (local.get $env) (local.get $locals))))
          (local.set $res (i32.const 0))
          (if (i32.eq (local.get $a1) (i32.const 0)) (then (local.set $res (i32.add (local.get $lhs) (local.get $rhs)))))
          (if (i32.eq (local.get $a1) (i32.const 1)) (then (local.set $res (i32.sub (local.get $lhs) (local.get $rhs)))))
          (if (i32.eq (local.get $a1) (i32.const 2)) (then (local.set $res (i32.mul (local.get $lhs) (local.get $rhs)))))
          (if (i32.eq (local.get $a1) (i32.const 3))
            (then (local.set $res (if (result i32) (i32.ne (local.get $rhs) (i32.const 0)) (then (i32.div_s (local.get $lhs) (local.get $rhs))) (else (i32.const 0)))))
          )
          (if (i32.eq (local.get $a1) (i32.const 4))
            (then (local.set $res (if (result i32) (i32.ne (local.get $rhs) (i32.const 0)) (then (i32.rem_s (local.get $lhs) (local.get $rhs))) (else (i32.const 0)))))
          )
          (if (i32.eq (local.get $a1) (i32.const 5)) (then (local.set $res (i32.eq (local.get $lhs) (local.get $rhs)))))
          (if (i32.eq (local.get $a1) (i32.const 6)) (then (local.set $res (i32.lt_s (local.get $lhs) (local.get $rhs)))))
          (if (i32.eq (local.get $a1) (i32.const 7)) (then (local.set $res (i32.le_s (local.get $lhs) (local.get $rhs)))))
          (if (i32.eq (local.get $a1) (i32.const 8)) (then (local.set $res (i32.xor (local.get $lhs) (local.get $rhs)))))
          (call $bump_stat (i32.const 9))
          (array.set $ObjArr (local.get $locals) (local.get $a0)
            (struct.new $IntObj (i32.const 1) (local.get $res)))
          (local.set $cursor (i32.add (local.get $cursor) (i32.const 20)))
          (br $step)
        )
      )

      ;; 7: UNPACK_CON(con_ref, field_idx, dst)
      (if (i32.eq (local.get $op) (i32.const 7))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (local.set $a2 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 12))))
          (local.set $obj (call $resolve_ref (local.get $a0) (local.get $env) (local.get $locals)))
          (block $uc_done (result (ref $HeapObj))
            (local.set $con (br_on_cast_fail $uc_done (ref $HeapObj) (ref $ConObj) (local.get $obj)))
            (array.set $ObjArr (local.get $locals) (local.get $a2)
              (array.get $ObjArr (struct.get $ConObj $fields (local.get $con)) (local.get $a1)))
            (local.get $obj)
          )
          (drop)
          (local.set $cursor (i32.add (local.get $cursor) (i32.const 16)))
          (br $step)
        )
      )

      ;; 8: COPY_REF(dst, src_ref)
      (if (i32.eq (local.get $op) (i32.const 8))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (array.set $ObjArr (local.get $locals) (local.get $a0)
            (call $resolve_ref (local.get $a1) (local.get $env) (local.get $locals)))
          (local.set $cursor (i32.add (local.get $cursor) (i32.const 12)))
          (br $step)
        )
      )

      ;; 9: RETURN_VAL(src_ref) -> tail-call return_whnf
      (if (i32.eq (local.get $op) (i32.const 9))
        (then
          (return_call_ref $ret_fn_t
            (call $resolve_ref (local.get $a0) (local.get $env) (local.get $locals))
            (local.get $cont)
            (ref.as_non_null (table.get $rt_ret (i32.const 0)))
          )
        )
      )

      ;; 10: ENTER(src_ref) -> tail-call enter_obj
      (if (i32.eq (local.get $op) (i32.const 10))
        (then
          (return_call_ref $enter_fn_t
            (call $resolve_ref (local.get $a0) (local.get $env) (local.get $locals))
            (local.get $cont)
            (ref.as_non_null (table.get $rt_enter (i32.const 0)))
          )
        )
      )

      ;; 11: TAIL_APP(fn_ref, n_args, args...)
      (if (i32.eq (local.get $op) (i32.const 11))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (local.set $tmp_arr
            (call $read_ref_array (i32.add (local.get $cursor) (i32.const 12)) (local.get $a1) (local.get $env) (local.get $locals)))
          (return_call $apply_obj
            (call $resolve_ref (local.get $a0) (local.get $env) (local.get $locals))
            (local.get $tmp_arr)
            (local.get $cont)
          )
        )
      )

      ;; 12: CASE(scrut_ref, cont_id, n_env, refs...)
      (if (i32.eq (local.get $op) (i32.const 12))
        (then
          (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
          (local.set $a2 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 12))))
          (local.set $tmp_arr
            (call $read_ref_array (i32.add (local.get $cursor) (i32.const 16)) (local.get $a2) (local.get $env) (local.get $locals)))
          (local.set $desc (call $blk_desc (local.get $a1)))
          (local.set $case_locals (array.new $ObjArr (ref.null $HeapObj) (i32.load (i32.add (local.get $desc) (i32.const 16)))))
          (local.set $case_frame
            (struct.new $ContFrame
              (i32.const 1)
              (local.get $a1)
              (local.get $tmp_arr)
              (local.get $case_locals)
              (ref.null $ThkObj)
              (ref.null $ObjArr)
              (local.get $cont)
            )
          )
          (return_call_ref $enter_fn_t
            (call $resolve_ref (local.get $a0) (local.get $env) (local.get $locals))
            (local.get $case_frame)
            (ref.as_non_null (table.get $rt_enter (i32.const 0)))
          )
        )
      )

      ;; 13: CASE_DISP(scrut_loc, def_id, n_alts, (match_tag, alt_id)*n_alts)
      (local.set $a1 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 8))))
      (local.set $a2 (call $rd_i32 (i32.add (local.get $cursor) (i32.const 12))))
      (local.set $obj (ref.as_non_null (array.get $ObjArr (local.get $locals) (local.get $a0))))
      (local.set $scrut_tag (i32.const -999999))
      (block $cd_checked
        (block $not_con (result (ref $HeapObj))
          (local.set $con (br_on_cast_fail $not_con (ref $HeapObj) (ref $ConObj) (local.get $obj)))
          (local.set $scrut_tag (struct.get $ConObj $con_tag (local.get $con)))
          (br $cd_checked)
        )
        (local.set $scrut_tag (call $extract_int))
      )
      (local.set $alt_id (local.get $a1))
      (local.set $i (i32.const 0))
      (block $matched
        (loop $ml
          (br_if $matched (i32.ge_u (local.get $i) (local.get $a2)))
          (if (i32.eq
                (call $rd_i32 (i32.add (local.get $cursor) (i32.add (i32.const 16) (i32.shl (local.get $i) (i32.const 3)))))
                (local.get $scrut_tag))
            (then
              (local.set $alt_id
                (call $rd_i32 (i32.add (local.get $cursor) (i32.add (i32.const 20) (i32.shl (local.get $i) (i32.const 3))))))
              (br $matched)
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $ml)
        )
      )
      (local.set $desc (call $blk_desc (local.get $alt_id)))
      (local.set $new_locals (array.new $ObjArr (ref.null $HeapObj) (i32.load (i32.add (local.get $desc) (i32.const 16)))))
      (array.set $ObjArr (local.get $new_locals) (i32.const 0) (local.get $obj))
      (return_call_ref $exec_fn_t
        (local.get $alt_id)
        (local.get $env)
        (local.get $new_locals)
        (local.get $cont)
        (ref.as_non_null (table.get $rt_exec (i32.const 0)))
      )
    )
    (unreachable)
  )

  (elem (table $rt_enter) (i32.const 0) (ref $enter_fn_t) (ref.func $enter_obj))
  (elem (table $rt_ret) (i32.const 0) (ref $ret_fn_t) (ref.func $return_whnf))
  (elem (table $rt_exec) (i32.const 0) (ref $exec_fn_t) (ref.func $exec_code))

  (func (export "stg_gc_eval") (param $p_ptr i32) (param $s_ptr i32) (result i32)
    (local $entry_id i32)
    (local $desc i32)
    (local $n_locals i32)
    (local $locals (ref $ObjArr))
    (local $res (ref $HeapObj))
    (local $con (ref $ConObj))

    (global.set $prog_ptr (local.get $p_ptr))
    (global.set $stats_ptr (local.get $s_ptr))
    (if (ref.is_null (global.get $empty_arr))
      (then (global.set $empty_arr (array.new $ObjArr (ref.null $HeapObj) (i32.const 0))))
    )

    (local.set $entry_id (i32.load (i32.add (local.get $p_ptr) (i32.const 4))))
    (local.set $desc (call $blk_desc (local.get $entry_id)))
    (local.set $n_locals (i32.load (i32.add (local.get $desc) (i32.const 16))))
    (local.set $locals (array.new $ObjArr (ref.null $HeapObj) (local.get $n_locals)))

    (local.set $res
      (call_ref $exec_fn_t
        (local.get $entry_id)
        (ref.as_non_null (global.get $empty_arr))
        (local.get $locals)
        (ref.null $ContFrame)
        (ref.as_non_null (table.get $rt_exec (i32.const 0)))
      )
    )

    ;; Return IntVal or ConTag * 1000003
    (block $not_con (result (ref $HeapObj))
      (local.set $con (br_on_cast_fail $not_con (ref $HeapObj) (ref $ConObj) (local.get $res)))
      (return (i32.mul (struct.get $ConObj $con_tag (local.get $con)) (i32.const 1000003)))
    )
    (call $extract_int)
  )
)
