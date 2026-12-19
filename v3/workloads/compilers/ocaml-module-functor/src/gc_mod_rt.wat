(module
  (import "main" "memory" (memory $m0 1))

  ;; WasmGC ML Module/Signature/Functor Runtime Domain
  (rec
    (type $mod_item (sub (struct (field $kind i32) (field $name_hash i32))))
    ;; Type component carrying unique stamp + optional manifest target stamp
    (type $ty_comp (sub final $mod_item (struct
      (field $kind i32)
      (field $name_hash i32)
      (field $stamp i32)
      (field $manifest_stamp i32)
    )))
    ;; Value component carrying scheme hash + stamp dependency
    (type $val_comp (sub final $mod_item (struct
      (field $kind i32)
      (field $name_hash i32)
      (field $scheme_hash i32)
      (field $dep_stamp i32)
    )))
    (type $item_arr (array (ref null $mod_item)))
    ;; Structure environment holding array of module items + identity stamp
    (type $struct_env (sub final $mod_item (struct
      (field $kind i32)
      (field $name_hash i32)
      (field $env_stamp i32)
      (field $items (ref $item_arr))
    )))
    ;; Typed function reference for functor application: (func (env, arg_env, fresh_stamp) -> result_env)
    (type $functor_fn (func (param (ref null $struct_env)) (param (ref $struct_env)) (param i32) (result (ref $struct_env))))
    (type $functor_clos (sub final $mod_item (struct
      (field $kind i32)
      (field $name_hash i32)
      (field $fun_stamp i32)
      (field $is_generative i32)
      (field $fn (ref $functor_fn))
      (field $captured (ref null $struct_env))
    )))
  )

  ;; Applicative memoization cache entry in GC heap
  (type $app_cache_entry (struct
    (field $fun_stamp i32)
    (field $arg_stamp i32)
    (field $res_env (ref $struct_env))
    (field $next (ref null $app_cache_entry))
  ))

  (global $next_stamp (mut i32) (i32.const 1000))
  (global $app_cache (mut (ref null $app_cache_entry)) (ref.null $app_cache_entry))

  (elem declare func $apply_ord_to_map $apply_compose_functor)

  (func $fresh_stamp (result i32)
    (local $s i32)
    (local.set $s (global.get $next_stamp))
    (global.set $next_stamp (i32.add (local.get $s) (i32.const 1)))
    (local.get $s)
  )

  (func $cache_lookup (param $f_stamp i32) (param $a_stamp i32) (result (ref null $struct_env))
    (local $cur (ref null $app_cache_entry))
    (local $ent (ref $app_cache_entry))
    (local.set $cur (global.get $app_cache))
    (block $done
      (loop $lp
        (br_if $done (ref.is_null (local.get $cur)))
        (local.set $ent (ref.as_non_null (local.get $cur)))
        (if (i32.and
              (i32.eq (struct.get $app_cache_entry $fun_stamp (local.get $ent)) (local.get $f_stamp))
              (i32.eq (struct.get $app_cache_entry $arg_stamp (local.get $ent)) (local.get $a_stamp)))
          (then (return (struct.get $app_cache_entry $res_env (local.get $ent))))
        )
        (local.set $cur (struct.get $app_cache_entry $next (local.get $ent)))
        (br $lp)
      )
    )
    (ref.null $struct_env)
  )

  ;; Functor body: MakeMap(K : ORD) -> produces MAP struct with key = K.t and abstract map t
  (func $apply_ord_to_map (type $functor_fn)
    (param $cap (ref null $struct_env)) (param $arg (ref $struct_env)) (param $res_stamp i32)
    (result (ref $struct_env))
    (local $arg_items (ref $item_arr))
    (local $k_stamp i32)
    (local $item0 (ref null $mod_item))
    (local $tc (ref $ty_comp))
    (local $out_items (ref $item_arr))

    (local.set $k_stamp (struct.get $struct_env $env_stamp (local.get $arg)))
    (local.set $arg_items (struct.get $struct_env $items (local.get $arg)))
    (if (i32.gt_u (array.len (local.get $arg_items)) (i32.const 0))
      (then
        (local.set $item0 (array.get $item_arr (local.get $arg_items) (i32.const 0)))
        (if (i32.eqz (ref.is_null (local.get $item0)))
          (then
            (block $not_tc
              (block $is_tc (result (ref $ty_comp))
                (drop (br_on_cast $is_tc (ref $mod_item) (ref $ty_comp) (ref.as_non_null (local.get $item0))))
                (br $not_tc)
              )
              (local.set $tc)
              (local.set $k_stamp (struct.get $ty_comp $stamp (local.get $tc)))
            )
          )
        )
      )
    )

    ;; Build MAP structure items: type key = K.t, abstract type t = res_stamp, val find : key -> t -> int
    (local.set $out_items (array.new_fixed $item_arr 3
      (struct.new $ty_comp (i32.const 1) (i32.const 0x6b6579) (local.get $k_stamp) (local.get $k_stamp))
      (struct.new $ty_comp (i32.const 1) (i32.const 0x74) (local.get $res_stamp) (i32.const 0))
      (struct.new $val_comp (i32.const 2) (i32.const 0x66696e64) (i32.xor (local.get $k_stamp) (local.get $res_stamp)) (local.get $res_stamp))
    ))
    (struct.new $struct_env (i32.const 3) (i32.const 0x4d4150) (local.get $res_stamp) (local.get $out_items))
  )

  ;; Higher-order functor body: wraps argument stamp with captured outer stamp
  (func $apply_compose_functor (type $functor_fn)
    (param $cap (ref null $struct_env)) (param $arg (ref $struct_env)) (param $res_stamp i32)
    (result (ref $struct_env))
    (local $cap_stamp i32)
    (local $arg_stamp i32)
    (local $out_items (ref $item_arr))
    (local.set $cap_stamp (i32.const 0))
    (if (i32.eqz (ref.is_null (local.get $cap)))
      (then (local.set $cap_stamp (struct.get $struct_env $env_stamp (ref.as_non_null (local.get $cap)))))
    )
    (local.set $arg_stamp (struct.get $struct_env $env_stamp (local.get $arg)))
    (local.set $out_items (array.new_fixed $item_arr 2
      (struct.new $ty_comp (i32.const 1) (i32.const 0x74) (local.get $res_stamp) (i32.xor (local.get $cap_stamp) (local.get $arg_stamp)))
      (struct.new $val_comp (i32.const 2) (i32.const 0x617070) (i32.add (local.get $res_stamp) (local.get $arg_stamp)) (local.get $res_stamp))
    ))
    (struct.new $struct_env (i32.const 3) (i32.const 0x434f4d50) (local.get $res_stamp) (local.get $out_items))
  )

  ;; Invoke WasmGC functor closure with applicative memoization vs generative fresh stamps
  (func $invoke_functor (param $fc (ref $functor_clos)) (param $arg (ref $struct_env)) (result (ref $struct_env))
    (local $f_stamp i32)
    (local $a_stamp i32)
    (local $cached (ref null $struct_env))
    (local $fresh i32)
    (local $res (ref $struct_env))

    (local.set $f_stamp (struct.get $functor_clos $fun_stamp (local.get $fc)))
    (local.set $a_stamp (struct.get $struct_env $env_stamp (local.get $arg)))

    (if (i32.eqz (struct.get $functor_clos $is_generative (local.get $fc)))
      (then
        (local.set $cached (call $cache_lookup (local.get $f_stamp) (local.get $a_stamp)))
        (if (i32.eqz (ref.is_null (local.get $cached)))
          (then (return (ref.as_non_null (local.get $cached))))
        )
      )
    )

    (local.set $fresh (call $fresh_stamp))
    (local.set $res (call_ref $functor_fn
      (struct.get $functor_clos $captured (local.get $fc))
      (local.get $arg)
      (local.get $fresh)
      (struct.get $functor_clos $fn (local.get $fc))
    ))

    (if (i32.eqz (struct.get $functor_clos $is_generative (local.get $fc)))
      (then
        (global.set $app_cache (struct.new $app_cache_entry
          (local.get $f_stamp)
          (local.get $a_stamp)
          (local.get $res)
          (global.get $app_cache)
        ))
      )
    )
    (local.get $res)
  )

  ;; Hash all items inside a WasmGC structure environment using br_on_cast subtype dispatch
  (func $hash_struct_env (param $env (ref $struct_env)) (result i32)
    (local $items (ref $item_arr))
    (local $len i32)
    (local $i i32)
    (local $acc i32)
    (local $it (ref null $mod_item))
    (local $nn (ref $mod_item))
    (local $tc (ref $ty_comp))
    (local $vc (ref $val_comp))
    (local $se (ref $struct_env))

    (local.set $acc (struct.get $struct_env $env_stamp (local.get $env)))
    (local.set $items (struct.get $struct_env $items (local.get $env)))
    (local.set $len (array.len (local.get $items)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $it (array.get $item_arr (local.get $items) (local.get $i)))
        (if (i32.eqz (ref.is_null (local.get $it)))
          (then
            (local.set $nn (ref.as_non_null (local.get $it)))
            (block $next_item
              (block $is_tc (result (ref $ty_comp))
                (drop (br_on_cast $is_tc (ref $mod_item) (ref $ty_comp) (local.get $nn)))
                (block $is_vc (result (ref $val_comp))
                  (drop (br_on_cast $is_vc (ref $mod_item) (ref $val_comp) (local.get $nn)))
                  (block $is_se (result (ref $struct_env))
                    (drop (br_on_cast $is_se (ref $mod_item) (ref $struct_env) (local.get $nn)))
                    (br $next_item)
                  )
                  (local.set $se)
                  (local.set $acc (i32.xor (i32.mul (local.get $acc) (i32.const 16777619))
                    (struct.get $struct_env $env_stamp (local.get $se))))
                  (br $next_item)
                )
                (local.set $vc)
                (local.set $acc (i32.xor (i32.mul (local.get $acc) (i32.const 16777619))
                  (struct.get $val_comp $scheme_hash (local.get $vc))))
                (br $next_item)
              )
              (local.set $tc)
              (local.set $acc (i32.xor (i32.mul (local.get $acc) (i32.const 16777619))
                (i32.add (struct.get $ty_comp $stamp (local.get $tc))
                         (struct.get $ty_comp $manifest_stamp (local.get $tc)))))
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )

  ;; Called from Rust elaborator: exercises applicative & generative WasmGC functor closures
  ;; records_ptr: array of (arg_stamp, is_gen, expected_same_idx) structs (12 bytes each)
  (func (export "eval_gc_module_env") (param $records_ptr i32) (param $count i32) (result i32)
    (local $i i32)
    (local $ptr i32)
    (local $arg_stamp i32)
    (local $is_gen i32)
    (local $mode i32)
    (local $arg_env (ref $struct_env))
    (local $f_app (ref $functor_clos))
    (local $f_gen (ref $functor_clos))
    (local $f_ho (ref $functor_clos))
    (local $res1 (ref $struct_env))
    (local $res2 (ref $struct_env))
    (local $acc i32)

    ;; Reset deterministic state on every benchmark() invocation
    (global.set $next_stamp (i32.const 1000))
    (global.set $app_cache (ref.null $app_cache_entry))

    (local.set $f_app (struct.new $functor_clos
      (i32.const 4) (i32.const 0x4d6170) (i32.const 77) (i32.const 0)
      (ref.func $apply_ord_to_map) (ref.null $struct_env)
    ))
    (local.set $f_gen (struct.new $functor_clos
      (i32.const 4) (i32.const 0x47656e) (i32.const 88) (i32.const 1)
      (ref.func $apply_ord_to_map) (ref.null $struct_env)
    ))
    (local.set $f_ho (struct.new $functor_clos
      (i32.const 4) (i32.const 0x484f) (i32.const 99) (i32.const 0)
      (ref.func $apply_compose_functor) (ref.null $struct_env)
    ))

    (local.set $acc (i32.const 0x811c9dc5))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $ptr (i32.add (local.get $records_ptr) (i32.mul (local.get $i) (i32.const 12))))
        (local.set $arg_stamp (i32.load (local.get $ptr)))
        (local.set $is_gen (i32.load (i32.add (local.get $ptr) (i32.const 4))))
        (local.set $mode (i32.load (i32.add (local.get $ptr) (i32.const 8))))

        (local.set $arg_env (struct.new $struct_env
          (i32.const 3)
          (local.get $arg_stamp)
          (local.get $arg_stamp)
          (array.new_fixed $item_arr 1
            (struct.new $ty_comp (i32.const 1) (i32.const 0x74) (local.get $arg_stamp) (i32.const 0))
          )
        ))

        (if (i32.ne (local.get $is_gen) (i32.const 0))
          (then
            (local.set $res1 (call $invoke_functor (local.get $f_gen) (local.get $arg_env)))
            (local.set $res2 (call $invoke_functor (local.get $f_gen) (local.get $arg_env)))
            ;; Generative functor MUST yield distinct stamps
            (if (i32.ne (struct.get $struct_env $env_stamp (local.get $res1))
                        (struct.get $struct_env $env_stamp (local.get $res2)))
              (then (local.set $acc (i32.add (local.get $acc) (i32.const 1))))
            )
          )
          (else
            (if (i32.eq (local.get $mode) (i32.const 0))
              (then
                (local.set $res1 (call $invoke_functor (local.get $f_app) (local.get $arg_env)))
                (local.set $res2 (call $invoke_functor (local.get $f_app) (local.get $arg_env)))
                ;; Applicative functor on same arg MUST yield identical stamp
                (if (i32.eq (struct.get $struct_env $env_stamp (local.get $res1))
                            (struct.get $struct_env $env_stamp (local.get $res2)))
                  (then (local.set $acc (i32.add (local.get $acc) (i32.const 17))))
                )
              )
              (else
                (local.set $res1 (call $invoke_functor (local.get $f_ho) (local.get $arg_env)))
                (local.set $res2 (call $invoke_functor (local.get $f_ho) (local.get $res1)))
              )
            )
          )
        )
        (local.set $acc (i32.xor (i32.mul (local.get $acc) (i32.const 31)) (call $hash_struct_env (local.get $res1))))
        (local.set $acc (i32.xor (i32.mul (local.get $acc) (i32.const 31)) (call $hash_struct_env (local.get $res2))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
