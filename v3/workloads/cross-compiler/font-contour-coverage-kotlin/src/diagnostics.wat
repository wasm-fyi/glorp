(module
  ;; Fail if the runtime requests host entropy. Fixtures use no randomized APIs.
  (func (export "random_get") (param i32 i32) (result i32) unreachable)
)
