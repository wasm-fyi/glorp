(module
  (import "main" "memory" (memory $m0 1))
  (import "main" "whca_plan_agent_inner" (func $whca_plan_agent_inner (param i32 i32) (result i32)))

  ;; Wasm 3.0 exception tag when spacetime search exhausts window without a conflict-free route
  (tag $tag_whca_blocked (param i32 i32))

  (func (export "whca_throw_blocked") (param $agent i32) (param $tick i32)
    (throw $tag_whca_blocked (local.get $agent) (local.get $tick))
  )

  (func (export "whca_try_plan_agent") (param $agent i32) (param $base_t i32) (result i32)
    (local $ag i32)
    (local $tk i32)
    (block $on_blocked (result i32 i32)
      (try_table (result i32) (catch $tag_whca_blocked $on_blocked)
        (call $whca_plan_agent_inner (local.get $agent) (local.get $base_t))
      )
      (return)
    )
    (local.set $tk)
    (local.set $ag)
    (i32.sub (i32.const -1) (local.get $ag))
  )
)
