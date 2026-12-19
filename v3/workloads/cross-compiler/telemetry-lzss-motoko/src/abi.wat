(module
  ;; The successful benchmark returns through a typed core export. Diagnostic
  ;; output from Motoko's runtime fails closed inside the module.
  (func (export "fd_write") (param i32 i32 i32 i32) (result i32) unreachable)
)
