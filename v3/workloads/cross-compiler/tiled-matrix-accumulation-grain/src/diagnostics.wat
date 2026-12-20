(module
  ;; Grain calls fd_write on a fatal diagnostic. Trap instead of performing host I/O.
  (func (export "fd_write") (param i32 i32 i32 i32) (result i32) unreachable)
)
