(module
  (import "js2" "compilerChecksum" (func $checksum (result f64)))
  (func (export "benchmark") (result i32)
    (i32.trunc_f64_u (call $checksum)))
)
