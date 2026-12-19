pub const WAT_FIB_FOLDED =
    \\(module
    \\  ;; Iterative Fibonacci using folded S-exprs and labeled loop
    \\  (func $fib (export "fib") (param $n i32) (result i32)
    \\    (local $a i32)
    \\    (local $b i32)
    \\    (local $i i32)
    \\    (local.set $a (i32.const 0))
    \\    (local.set $b (i32.const 1))
    \\    (local.set $i (i32.const 0))
    \\    (block $done
    \\      (loop $next
    \\        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
    \\        (local.set $b (i32.add (local.get $a) (local.tee $a (local.get $b))))
    \\        (local.set $i (i32.add (local.get $i) (i32.const 1)))
    \\        (br $next)
    \\      )
    \\    )
    \\    (local.get $a)
    \\  )
    \\)
;

pub const WAT_MULTIVALUE_DISPATCH =
    \\(module
    \\  (; Multi-value types + reference-types table + elem dispatch ;)
    \\  (type $binop (func (param i32 i32) (result i32 i32)))
    \\  (table 4 funcref)
    \\  (global $seed (mut i32) (i32.const 0x1337))
    \\  (func $divmod (type $binop)
    \\    (i32.div_u (local.get 0) (local.get 1))
    \\    (i32.rem_u (local.get 0) (local.get 1))
    \\  )
    \\  (func $minmax (param $x i32) (param $y i32) (result i32 i32)
    \\    (if (result i32 i32) (i32.lt_s (local.get $x) (local.get $y))
    \\      (then (local.get $x) (local.get $y))
    \\      (else (local.get $y) (local.get $x))
    \\    )
    \\  )
    \\  (func $dispatch (export "dispatch") (param $op i32) (param $a i32) (param $b i32) (result i32 i32)
    \\    (if (result i32 i32) (ref.is_null (table.get 0 (local.get $op)))
    \\      (then (i32.const 0) (i32.const -1))
    \\      (else
    \\        (local.get $a)
    \\        (local.get $b)
    \\        (local.get $op)
    \\        (call_indirect (type $binop))
    \\      )
    \\    )
    \\  )
    \\  (elem (i32.const 0) func $divmod $minmax)
    \\)
;

pub const WAT_DATA_MEMORY =
    \\(module
    \\  (memory 1 4)
    \\  (export "mem" (memory 0))
    \\  (data (i32.const 0x100) "glorp-wasm2\00\01\02\ff\n\t\"\\")
    \\  (data (i32.const 0x200) "second-segment-payload")
    \\  (func $sum_bytes (export "sum_bytes") (param $ptr i32) (param $len i32) (result i32)
    \\    (local $acc i32)
    \\    (local $end i32)
    \\    (local.set $end (i32.add (local.get $ptr) (local.get $len)))
    \\    (block $break
    \\      (loop $top
    \\        (br_if $break (i32.ge_u (local.get $ptr) (local.get $end)))
    \\        (local.set $acc (i32.add (local.get $acc) (i32.load8_u offset=0 align=1 (local.get $ptr))))
    \\        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
    \\        (br $top)
    \\      )
    \\    )
    \\    (local.get $acc)
    \\  )
    \\  (func $init_copy (param $dst i32) (param $src i32) (param $n i32)
    \\    (memory.copy (local.get $dst) (local.get $src) (local.get $n))
    \\  )
    \\  (start $init_copy)
    \\)
;

pub const WAT_NESTED_COMMENTS_AND_LINEAR =
    \\(module $expr_mix
    \\  (; outer (; nested ;) comment ;)
    \\  (import "env" "log" (func $log (param i32)))
    \\  (func $calc (export "calc") (param $x i32) (param $y i32) (result i64)
    \\    (local $tmp i32)
    \\    local.get $x
    \\    local.get $y
    \\    i32.xor
    \\    local.set $tmp
    \\    (if (result i64) (i32.eqz (local.get $tmp))
    \\      (then (i64.const 1_000_000))
    \\      (else
    \\        (i64.add
    \\          (i64.const 0xDEAD_BEEF)
    \\          (i64.mul (i64.const 42) (i64.const 7))
    \\        )
    \\      )
    \\    )
    \\  )
    \\)
;

pub const WAT_MALFORMED_LABEL =
    \\(module (func (block $a (br $missing))))
;
