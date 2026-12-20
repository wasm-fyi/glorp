(module
  (import "grain" "grainChecksum" (func $checksum (result i32)))
  ;; Grain immediate integers use bit zero as the tag. The checksum is under 2^24.
  (func (export "benchmark") (result i32)
    (i32.shr_s (call $checksum) (i32.const 1)))
)
