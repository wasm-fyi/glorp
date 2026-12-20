(module
  ;; This freestanding numeric fixture has no clock input. The legacy runtime
  ;; reads time for its internal accounting and traps on fatal diagnostics.
  (func (export "currentTimeMillis") (result f64) (f64.const 0))
  (func (export "logString") (param i32) unreachable)
  (func (export "logInt") (param i32) unreachable)
  (func (export "logOutOfMemory") unreachable)
)
