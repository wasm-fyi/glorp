(module
  (import "env" "memory" (memory $mem 1))

  ;; Extended-const block buffer geometry constants (32x32 block = 1024 pixels, 16 cols)
  (global $BLOCK_PIXELS i32 (i32.mul (i32.const 32) (i32.const 32)))
  (global $BLK_COL_BYTES i32 (i32.mul (i32.const 1024) (i32.const 4)))
  (global $SALT i32 (i32.add (i32.mul (i32.const 13) (i32.const 1024)) (i32.const 0x9e3779b9)))

  (func (export "bmfr_extconst_salt") (result i32)
    (global.get $SALT)
  )

  ;; Branch-hinted feature variance / rank guard:
  ;; Returns 1 if Householder column norm^2 is non-degenerate (>= eps), else 0 (skip rank-deficient feature).
  (func (export "bmfr_hint_col_active") (param $norm_sq f32) (param $eps f32) (result i32)
    (@metadata.code.branch_hint "\01")
    (if (f32.ge (local.get $norm_sq) (local.get $eps))
      (then (return (i32.const 1)))
    )
    (i32.const 0)
  )

  ;; Branch-hinted R_ii diagonal stability check for back-substitution:
  ;; Returns 1 if |R_ii| >= eps (normal solve), 0 if near-singular (regularize weight to 0).
  (func (export "bmfr_hint_r_diag_ok") (param $r_ii f32) (param $eps f32) (result i32)
    (@metadata.code.branch_hint "\01")
    (if (f32.ge (f32.abs (local.get $r_ii)) (local.get $eps))
      (then (return (i32.const 1)))
    )
    (i32.const 0)
  )

  ;; Bulk-memory zero fill of a single 1024-float feature column
  (func (export "bmfr_zero_col") (param $col_ptr i32)
    (memory.fill $mem (local.get $col_ptr) (i32.const 0) (global.get $BLK_COL_BYTES))
  )

  (func (export "bmfr_block_pixels") (result i32)
    (global.get $BLOCK_PIXELS)
  )
)
