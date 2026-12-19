(module
  (import "main" "memory" (memory $m0 1))

  ;; Wasm 3.0 Typed Exceptions for Kdb+ IPC wire-frame parsing validation
  (tag $e_bad_ipc (param i32))

  ;; Typed function reference for tail-call binary search in sorted timestamp column
  ;; (ts_ptr, lo, hi, target_ts) -> matched index or -1
  (type $aj_seek_fn (func (param i32 i32 i32 i64) (result i32)))
  (table $aj_tbl 2 (ref null $aj_seek_fn))

  (func $parse_ipc_inner (param $buf i32) (param $len i32) (result i32)
    (local $endian i32)
    (local $msg_type i32)
    (local $declared_len i32)
    (local $qtype i32)
    (local $n_elems i32)

    (if (i32.lt_u (local.get $len) (i32.const 16))
      (then (throw $e_bad_ipc (i32.const 1)))
    )
    ;; Byte 0: endian (1 = little endian)
    (local.set $endian (i32.load8_u $m0 (local.get $buf)))
    (if (i32.ne (local.get $endian) (i32.const 1))
      (then (throw $e_bad_ipc (i32.const 2)))
    )
    ;; Byte 1: msg_type (0=async, 1=sync, 2=resp)
    (local.set $msg_type (i32.load8_u $m0 (i32.add (local.get $buf) (i32.const 1))))
    (if (i32.gt_u (local.get $msg_type) (i32.const 2))
      (then (throw $e_bad_ipc (i32.const 3)))
    )
    ;; Bytes 4..8: declared total length
    (local.set $declared_len (i32.load $m0 (i32.add (local.get $buf) (i32.const 4))))
    (if (i32.ne (local.get $declared_len) (local.get $len))
      (then (throw $e_bad_ipc (i32.const 4)))
    )
    ;; Byte 8: Kdb+ vector/table type tag (98=table, 99=dict, 6=i32, 7=i64, 9=f64, 11=sym, 12=timestamp)
    (local.set $qtype (i32.load8_u $m0 (i32.add (local.get $buf) (i32.const 8))))
    (if (i32.and
          (i32.ne (local.get $qtype) (i32.const 98))
          (i32.and (i32.lt_u (local.get $qtype) (i32.const 6)) (i32.gt_u (local.get $qtype) (i32.const 12)))
        )
      (then (throw $e_bad_ipc (i32.const 5)))
    )
    (if (i32.eq (local.get $qtype) (i32.const 255))
      (then (throw $e_bad_ipc (i32.const 6)))
    )
    ;; Bytes 10..14: element count
    (local.set $n_elems (i32.load $m0 (i32.add (local.get $buf) (i32.const 10))))
    (local.get $n_elems)
  )

  ;; Catch wrapper using Wasm 3.0 try_table: returns >= 0 element count on valid frame,
  ;; or -(err_code) on thrown $e_bad_ipc exception.
  (func (export "ipc_validate_frame") (param $buf i32) (param $len i32) (result i32)
    (local $err i32)
    (block $on_err (result i32)
      (try_table (result i32) (catch $e_bad_ipc $on_err)
        (return (call $parse_ipc_inner (local.get $buf) (local.get $len)))
      )
      (return)
    )
    (local.set $err)
    (i32.sub (i32.const 0) (local.get $err))
  )

  ;; Tail-recursive upper_bound - 1 for asof-join over sorted i64 timestamp slice [lo, hi)
  ;; Finds largest idx in [lo, hi) with ts[idx] <= target_ts, or -1 if none.
  (func $aj_bsearch_step (type $aj_seek_fn)
    (param $ts_ptr i32) (param $lo i32) (param $hi i32) (param $target i64) (result i32)
    (local $mid i32)
    (local $val i64)
    (if (i32.ge_u (local.get $lo) (local.get $hi))
      (then (return (i32.sub (local.get $lo) (i32.const 1))))
    )
    (local.set $mid
      (i32.add (local.get $lo) (i32.shr_u (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1)))
    )
    (local.set $val
      (i64.load $m0 (i32.add (local.get $ts_ptr) (i32.shl (local.get $mid) (i32.const 3))))
    )
    (if (i64.le_s (local.get $val) (local.get $target))
      (then
        (return_call_ref $aj_seek_fn
          (local.get $ts_ptr)
          (i32.add (local.get $mid) (i32.const 1))
          (local.get $hi)
          (local.get $target)
          (ref.as_non_null (table.get $aj_tbl (i32.const 0)))
        )
      )
    )
    (return_call_ref $aj_seek_fn
      (local.get $ts_ptr)
      (local.get $lo)
      (local.get $mid)
      (local.get $target)
      (ref.as_non_null (table.get $aj_tbl (i32.const 0)))
    )
  )

  (elem (table $aj_tbl) (i32.const 0) (ref $aj_seek_fn) (ref.func $aj_bsearch_step))

  (func (export "aj_tail_asof_idx")
    (param $ts_ptr i32) (param $start i32) (param $end i32) (param $target i64) (result i32)
    (local $res i32)
    (if (i32.ge_u (local.get $start) (local.get $end))
      (then (return (i32.const -1)))
    )
    (local.set $res
      (call_ref $aj_seek_fn
        (local.get $ts_ptr)
        (local.get $start)
        (local.get $end)
        (local.get $target)
        (ref.as_non_null (table.get $aj_tbl (i32.const 0)))
      )
    )
    (if (i32.lt_s (local.get $res) (local.get $start))
      (then (return (i32.const -1)))
    )
    (local.get $res)
  )
)
