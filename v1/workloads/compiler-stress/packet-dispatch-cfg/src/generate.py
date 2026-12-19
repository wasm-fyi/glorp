"""Generate an MVP decoder for a deterministic stream of sensor packet headers."""
import sys

CASES = 192


def generate():
    yield """(module
  (memory 1)
  ;; Packet classes share the same dispatch loop. Conditional transitions permit
  ;; entry into either side of the validation/normalization cycle.
  (func $packet (param $kind i32) (param $word i32) (param $phase i32) (result i32)
    (local $out i32) (local $state i32) (local $remaining i32) (local $x i32)
    (local.set $remaining (i32.const 5))
    (local.set $state (i32.and (local.get $phase) (i32.const 1)))
    (block $done
      (loop $dispatch
        (block $apply
          (block $normalize
            (br_table $normalize $apply $done (local.get $state))
          )
          ;; The zero-divisor and out-of-range paths reach a common fallback.
          (local.set $x (i32.and (local.get $word) (i32.const 255)))
          (if (i32.ne (local.get $x) (i32.const 0))
            (then
              (local.set $out (i32.add (local.get $out)
                (i32.div_u (local.get $word) (local.get $x))))
              (local.set $out (i32.add (local.get $out)
                (i32.rem_u (local.get $word) (local.get $x))))
              (local.set $out (i32.add (local.get $out)
                (i32.trunc_f64_s (f64.div (f64.convert_i32_u (local.get $x)) (f64.const 3)))))
            )
            (else
              ;; NaN takes the fallback arm. Truncation is restricted to finite inputs.
              (local.set $out (i32.add (local.get $out)
                (if (result i32) (f64.ne (f64.const nan) (f64.const nan))
                  (then (i32.const 7)) (else (i32.trunc_f64_s (f64.const nan))))))
          )
          )
          (local.set $state (i32.const 1))
          (br $dispatch)
        )
        (block $class_done"""
    for kind in reversed(range(CASES)):
        yield f'          (block $class{kind}'
    yield '          (br_table ' + ' '.join(f'$class{k}' for k in range(CASES)) + ' $class_done (local.get $kind))'
    for kind in range(CASES):
        yield '          )'
        # Every class gives distinct offsets and calibration constants. Six dependent
        # channels model calibration and preserve the full dispatch function.
        for channel in range(6):
            shift = (channel + kind) % 17
            factor = 3 + (kind * 13 + channel * 17) % 127
            bias = (kind + 25) * (channel + 7)
            yield f'''          (local.set $out
            (i32.add (i32.mul (local.get $out) (i32.const {factor}))
                     (i32.xor (i32.shr_u (local.get $word) (i32.const {shift})) (i32.const {bias}))))'''
        yield '          (br $class_done)'
    yield """
        )
        (local.set $word (i32.rotr (local.get $word) (i32.const 5)))
        (local.set $remaining (i32.sub (local.get $remaining) (i32.const 1)))
        (local.set $state (i32.mul (i32.eqz (local.get $remaining)) (i32.const 2)))
        (br $dispatch)
      )
    )
    (local.get $out)
  )
  (func (export "benchmark") (result i32)
    (local $i i32) (local $result i32) (local $address i32) (local $word i32)
    (loop $stream
      (local.set $address (i32.shl (i32.and (local.get $i) (i32.const 511)) (i32.const 2)))
      (i32.store (local.get $address) (i32.xor (i32.mul (local.get $i) (i32.const 31337)) (i32.const 0xa72934f1)))
      (local.set $word (i32.load (local.get $address)))
      (local.set $result (i32.xor (i32.rotl (local.get $result) (i32.const 3))
        (call $packet (i32.rem_u (local.get $i) (i32.const 192)) (local.get $word) (local.get $i))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $stream (i32.lt_u (local.get $i) (i32.const 8192)))
    )
    (local.get $result)
  )
)"""


def reference():
    mask = (1 << 32) - 1
    digest = 0
    for i in range(8192):
        word = i * 31337 ^ 0xa72934f1
        kind = i % CASES
        value = 0
        for round_no in range(5):
            if round_no != 0 or i % 2 == 0:
                divisor = word % 256
                value += word // divisor + word % divisor + divisor // 3 if divisor else 7
            for channel in range(6):
                value *= 3 + (kind * 13 + channel * 17) % 127
                value += (word >> ((channel + kind) % 17)) ^ ((kind + 25) * (channel + 7))
            value &= mask
            word = ((word >> 5) | (word << 27)) & mask
        digest = (((digest << 3) | (digest >> 29)) ^ value) & mask
    return digest


if __name__ == '__main__':
    if '--expected' in sys.argv:
        print(reference())
    else:
        print('\n'.join(generate()))
