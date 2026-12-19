(module
  (import "env" "memory" (memory $mem0 1))
  (import "env" "zo_exec_range" (func $zo_exec_range (param i32 i32 i32 i32) (result i64)))

  ;; WasmGC Continuation-Mark key-value list & Frame chain + Typed Prompt Handlers
  (rec
    (type $mark_kv
      (struct
        (field $key i32)
        (field $val (mut i64))
        (field $next (ref null $mark_kv))
      )
    )
    (type $mark_frame
      (struct
        (field $frame_id i32)
        (field $parent (ref null $mark_frame))
        (field $marks (mut (ref null $mark_kv)))
      )
    )
    (type $prompt_handler (func (param i32) (param i64) (result i64)))
  )

  ;; Native Wasm 3.0 prompt-abort exception tag: (prompt_tag_id, abort_val)
  (tag $prompt_abort (param i32 i64))

  ;; Current top continuation-mark frame & frame table
  (table $frames 512 (ref null $mark_frame))
  (table $handlers 8 (ref null $prompt_handler))

  (global $cur_frame (mut (ref null $mark_frame)) (ref.null $mark_frame))
  (global $next_fid (mut i32) (i32.const 1))
  (global $mark_writes (mut i32) (i32.const 0))
  (global $mark_overwrites (mut i32) (i32.const 0))
  (global $prompt_aborts (mut i32) (i32.const 0))

  ;; Typed prompt-abort handler functions invoked via call_ref
  ;; Handler 0: identity / pass-through abort value
  (func $h_id (type $prompt_handler) (param $tag i32) (param $v i64) (result i64)
    (local.get $v)
  )
  ;; Handler 1: tag-weighted recovery (v * 3 + tag * 17)
  (func $h_weighted (type $prompt_handler) (param $tag i32) (param $v i64) (result i64)
    (i64.add
      (i64.mul (local.get $v) (i64.const 3))
      (i64.extend_i32_s (i32.mul (local.get $tag) (i32.const 17)))
    )
  )
  ;; Handler 2: bounded fallback clamp (v ^ 0x5A5A)
  (func $h_xor (type $prompt_handler) (param $tag i32) (param $v i64) (result i64)
    (i64.xor (local.get $v) (i64.const 0x5A5A))
  )

  (elem (table $handlers) (i32.const 0) (ref $prompt_handler)
    (ref.func $h_id)
    (ref.func $h_weighted)
    (ref.func $h_xor)
  )

  (func (export "rk_reset")
    (global.set $cur_frame (ref.null $mark_frame))
    (global.set $next_fid (i32.const 1))
    (global.set $mark_writes (i32.const 0))
    (global.set $mark_overwrites (i32.const 0))
    (global.set $prompt_aborts (i32.const 0))
  )

  ;; Push a new WasmGC continuation-mark frame; returns frame token to restore on exit
  (func (export "rk_push_frame") (result i32)
    (local $fid i32)
    (local $nf (ref $mark_frame))
    (local.set $fid (global.get $next_fid))
    (if (i32.ge_u (local.get $fid) (i32.const 512))
      (then (return (i32.const 0)))
    )
    (local.set $nf
      (struct.new $mark_frame
        (local.get $fid)
        (global.get $cur_frame)
        (ref.null $mark_kv)
      )
    )
    (table.set $frames (local.get $fid) (local.get $nf))
    (global.set $cur_frame (local.get $nf))
    (global.set $next_fid (i32.add (local.get $fid) (i32.const 1)))
    (local.get $fid)
  )

  (func (export "rk_pop_frame") (param $fid i32)
    (local $f (ref null $mark_frame))
    (local.set $f (table.get $frames (local.get $fid)))
    (if (ref.is_null (local.get $f)) (then (return)))
    (global.set $cur_frame (struct.get $mark_frame $parent (ref.as_non_null (local.get $f))))
  )

  ;; with-continuation-mark: mutates existing key in current frame (tail-safe!) or prepends new $mark_kv
  (func (export "rk_set_mark") (param $key i32) (param $val i64)
    (local $f (ref $mark_frame))
    (local $cur (ref null $mark_kv))
    (local $node (ref $mark_kv))
    (if (ref.is_null (global.get $cur_frame))
      (then (drop (call $rk_push_frame_internal)))
    )
    (local.set $f (ref.as_non_null (global.get $cur_frame)))
    (local.set $cur (struct.get $mark_frame $marks (local.get $f)))
    (block $not_found
      (loop $scan
        (br_if $not_found (ref.is_null (local.get $cur)))
        (local.set $node (ref.as_non_null (local.get $cur)))
        (if (i32.eq (struct.get $mark_kv $key (local.get $node)) (local.get $key))
          (then
            (struct.set $mark_kv $val (local.get $node) (local.get $val))
            (global.set $mark_overwrites (i32.add (global.get $mark_overwrites) (i32.const 1)))
            (return)
          )
        )
        (local.set $cur (struct.get $mark_kv $next (local.get $node)))
        (br $scan)
      )
    )
    (struct.set $mark_frame $marks (local.get $f)
      (struct.new $mark_kv
        (local.get $key)
        (local.get $val)
        (struct.get $mark_frame $marks (local.get $f))
      )
    )
    (global.set $mark_writes (i32.add (global.get $mark_writes) (i32.const 1)))
  )

  (func $rk_push_frame_internal (result i32)
    (local $fid i32)
    (local $nf (ref $mark_frame))
    (local.set $fid (global.get $next_fid))
    (local.set $nf (struct.new $mark_frame (local.get $fid) (global.get $cur_frame) (ref.null $mark_kv)))
    (table.set $frames (local.get $fid) (local.get $nf))
    (global.set $cur_frame (local.get $nf))
    (global.set $next_fid (i32.add (local.get $fid) (i32.const 1)))
    (local.get $fid)
  )

  ;; continuation-mark-set->list: collects all marks matching $key across WasmGC frame chain into linear mem
  ;; Returns count of values written as i64 array at $out_ptr
  (func (export "rk_collect_marks") (param $key i32) (param $out_ptr i32) (param $max_n i32) (result i32)
    (local $f (ref null $mark_frame))
    (local $fn (ref $mark_frame))
    (local $kv (ref null $mark_kv))
    (local $kvn (ref $mark_kv))
    (local $cnt i32)
    (local.set $f (global.get $cur_frame))
    (local.set $cnt (i32.const 0))
    (block $done_frames
      (loop $walk_frames
        (br_if $done_frames (ref.is_null (local.get $f)))
        (br_if $done_frames (i32.ge_s (local.get $cnt) (local.get $max_n)))
        (local.set $fn (ref.as_non_null (local.get $f)))
        (local.set $kv (struct.get $mark_frame $marks (local.get $fn)))
        (block $done_kvs
          (loop $walk_kvs
            (br_if $done_kvs (ref.is_null (local.get $kv)))
            (local.set $kvn (ref.as_non_null (local.get $kv)))
            (if (i32.eq (struct.get $mark_kv $key (local.get $kvn)) (local.get $key))
              (then
                (i64.store $mem0
                  (i32.add (local.get $out_ptr) (i32.shl (local.get $cnt) (i32.const 3)))
                  (struct.get $mark_kv $val (local.get $kvn))
                )
                (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
              )
            )
            (local.set $kv (struct.get $mark_kv $next (local.get $kvn)))
            (br $walk_kvs)
          )
        )
        (local.set $f (struct.get $mark_frame $parent (local.get $fn)))
        (br $walk_frames)
      )
    )
    (local.get $cnt)
  )

  ;; Abort current continuation to prompt matching $tag
  (func (export "rk_abort") (param $tag i32) (param $val i64)
    (global.set $prompt_aborts (i32.add (global.get $prompt_aborts) (i32.const 1)))
    (throw $prompt_abort (local.get $tag) (local.get $val))
  )

  ;; Delimited prompt: runs zo_exec_range(chunk_id, start_pc, end_pc, depth) under Wasm try_table
  ;; Restores $saved_frame on abort; re-throws if aborted tag != $prompt_tag; otherwise invokes handler via call_ref!
  (func (export "rk_call_with_prompt")
    (param $prompt_tag i32) (param $handler_id i32)
    (param $chunk_id i32) (param $start_pc i32) (param $end_pc i32) (param $depth i32)
    (result i64)
    (local $saved_frame (ref null $mark_frame))
    (local $ab_tag i32)
    (local $ab_val i64)
    (local $res i64)
    (local.set $saved_frame (global.get $cur_frame))
    (block $aborted (result i32 i64)
      (try_table (catch $prompt_abort $aborted)
        (local.set $res (call $zo_exec_range (local.get $chunk_id) (local.get $start_pc) (local.get $end_pc) (local.get $depth)))
        (global.set $cur_frame (local.get $saved_frame))
        (return (local.get $res))
      )
    )
    (local.set $ab_val)
    (local.set $ab_tag)
    (global.set $cur_frame (local.get $saved_frame))
    (if (i32.ne (local.get $ab_tag) (local.get $prompt_tag))
      (then (throw $prompt_abort (local.get $ab_tag) (local.get $ab_val)))
    )
    (call_ref $prompt_handler
      (local.get $ab_tag)
      (local.get $ab_val)
      (ref.as_non_null (table.get $handlers (local.get $handler_id)))
    )
  )

  (func (export "rk_stat_writes") (result i32) (global.get $mark_writes))
  (func (export "rk_stat_overwrites") (result i32) (global.get $mark_overwrites))
  (func (export "rk_stat_aborts") (result i32) (global.get $prompt_aborts))
)
