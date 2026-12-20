(module
  (memory (export "memory") 3)
  (func (export "fill") (param $destination i32) (param $value i32) (param $bytes i32)
    local.get $destination
    local.get $value
    local.get $bytes
    memory.fill)
  (func (export "copy") (param $destination i32) (param $source i32) (param $bytes i32)
    local.get $destination
    local.get $source
    local.get $bytes
    memory.copy))
