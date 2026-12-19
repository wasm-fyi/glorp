(module
  ;; Wasm 3.0 Exceptions (tag, throw, try_table) for Mie domain guard recovery
  (import "env" "mie_checked_eval_c" (func $c_checked_eval (param f64 f64 f64 i32) (result i32)))

  (tag $mie_domain_err (param i32))

  (func (export "mie_throw_domain_err") (param $code i32)
    (local.get $code)
    (throw $mie_domain_err)
  )

  ;; Evaluates mie_checked_eval_c inside Wasm 3.0 try_table.
  ;; On invalid optical parameters, catches $mie_domain_err and returns negated error code.
  (func (export "mie_try_eval") (param $x f64) (param $m_re f64) (param $m_im f64) (param $out_ptr i32) (result i32)
    (local $err i32)
    (local.set $err
      (block $on_err (result i32)
        (try_table (catch $mie_domain_err $on_err)
          (return (call $c_checked_eval (local.get $x) (local.get $m_re) (local.get $m_im) (local.get $out_ptr)))
        )
        (return (i32.const 0))
      )
    )
    (i32.sub (i32.const 0) (local.get $err))
  )
)
