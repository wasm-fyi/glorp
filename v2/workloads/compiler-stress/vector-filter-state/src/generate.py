"""Generate a multi-channel fixed-point filter and its scalar reference."""
import sys

CHANNELS = 40
STEPS = 96


def generate():
    yield '(module (memory 1 2)'
    yield '  (func (export "benchmark") (result i32)'
    yield '    (local $i i32) (local $sum i32) (local $tag i32) (local $old i32)'
    yield '    (local $x v128) (local $changed v128)'
    for i in range(CHANNELS):
        yield f'    (local $filter{i} v128) (local $gain{i} f64) (local $count{i} i32)'
    yield '''
    (i32.store (i32.const 65532) (i32.const 0x5196c907))
    (local.set $old (memory.size))
    (if (i32.eq (local.get $old) (i32.const 1))
      (then (drop (memory.grow (i32.const 1))))
    )
    (if (i32.ne (i32.load (i32.const 65532)) (i32.const 0x5196c907)) (then unreachable))
    ;; The destination starts inside the source, across the old page boundary.
    (memory.copy (i32.const 65534) (i32.const 65532) (i32.const 4))
    (local.set $tag (i32.load (i32.const 65534)))
    (i32.const 0)
    (local.get $tag)
    (loop $sample (param i32 i32) (result i32 i32)
      (local.set $sum)
      (local.set $i)
      (local.set $x (i32x4.add (i32x4.splat (local.get $i))
        (v128.const i32x4 1 17 31 47)))'''
    for i in range(CHANNELS):
        yield f'''      (local.set $changed (i32x4.mul (local.get $x) (i32x4.splat (i32.const {i+1}))))
      (local.set $filter{i} (i32x4.add (local.get $changed)
        (i32x4.mul (local.get $filter{i}) (i32x4.splat (i32.const {3 + i % 11})))))
      (local.set $gain{i} (f64.add (local.get $gain{i})
        (f64.mul (f64.convert_i32_u (i32.and (i32x4.extract_lane {i % 4} (local.get $filter{i})) (i32.const 255)))
          (f64.const 0x1p-3))))
      (local.set $count{i} (i32.add (local.get $count{i})
        (i32.and (i32x4.extract_lane {(i + 1) % 4} (local.get $filter{i})) (i32.const 63))))'''
    yield f'''
      (local.set $sum (i32.rotl (i32.xor (local.get $sum) (i32x4.extract_lane 1 (local.get $filter0))) (i32.const 1)))
      (i32.add (local.get $i) (i32.const 1))
      (local.get $sum)
      (br_if $sample (i32.lt_u (local.get $i) (i32.const {STEPS - 1})))
    )
    (local.set $sum)
    (drop)'''
    for i in range(CHANNELS):
        yield f'''    (local.set $sum (i32.add (i32.mul (local.get $sum) (i32.const 33))
      (i32.xor (local.get $count{i}) (i32.trunc_f64_u (local.get $gain{i})))))'''
    yield '    (local.get $sum)))'


def reference():
    mask = (1 << 32) - 1
    state = [[0] * 4 for _ in range(CHANNELS)]
    gain = [0] * CHANNELS
    count = [0] * CHANNELS
    digest = 0x5196c907
    for tick in range(STEPS):
        for n, lanes in enumerate(state):
            for lane, bias in enumerate((1, 17, 31, 47)):
                lanes[lane] = ((tick + bias) * (n + 1) + lanes[lane] * (3 + n % 11)) & mask
            gain[n] += lanes[n % 4] & 255
            count[n] += lanes[(n + 1) % 4] & 63
        mixed = digest ^ state[0][1]
        digest = ((mixed << 1) | (mixed >> 31)) & mask
    for c, g in zip(count, gain):
        digest = (digest * 33 + (c ^ (g // 8))) & mask
    return digest


if __name__ == '__main__':
    if '--expected' in sys.argv:
        print(reference())
    else:
        print('\n'.join(generate()))
