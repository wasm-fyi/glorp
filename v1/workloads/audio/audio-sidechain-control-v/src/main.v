module main

__global (
    input []int
    control []int
)

@[export: 'benchmark']
fn benchmark() int {
    if input.len == 0 {
        input = []int{len: 2048, init: 0}
        control = []int{len: 2048, init: 0}
    }
    mut digest := 17
    for take in 0 .. 47 {
        for i in 0 .. input.len {
            signal := (i * 17 + take * 31 + i / 51 * 5) % 511
            input[i] = (signal - 255) * 47
            control[i] = (i * 51 + take * 11 + i / 37 * 29) % 20001
        }
        mut envelope := 0
        mut gain := 4096
        for i in 0 .. control.len {
            weight := if control[i] > envelope { 5 } else { 71 }
            envelope = (envelope * weight + control[i] * (72 - weight)) / 72
            threshold := 2400 + take * 71 % 2900
            mut desired := 4096
            if envelope > threshold {
                desired = (threshold + (envelope - threshold) / 4) * 4096 / envelope
            }
            balance := if desired < gain { 2 } else { 15 }
            gain = (gain * balance + desired * (16 - balance)) / 16
            sample := input[i] * gain / 4096
            digest = (digest * 31 + sample + 16000 + envelope % 111) % 16777213
        }
    }
    return digest
}
