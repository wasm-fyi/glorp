module main

__global (
    real_part []int
    imag_part []int
)

@[export: 'benchmark']
fn benchmark() int {
    if real_part.len == 0 {
        real_part = []int{len: 1752, init: 0}
        imag_part = []int{len: 1752, init: 0}
    }
    mut digest := 17
    for burst in 0 .. 47 {
        baseline_i := (burst * 13) % 31 - 15
        baseline_q := (burst * 17) % 29 - 14
        for i in 0 .. real_part.len {
            symbol := (i * 57 + i / 19 * 37 + burst * 31) % 16
            expected_i := if i < 32 { -54 } else { 36 * (symbol % 4) - 54 }
            expected_q := if i < 32 { 54 } else { 36 * (symbol / 4) - 54 }
            offset_i := (i * 13 + burst * 17 + i / 11 * 3) % 29 - 14
            offset_q := (i * 7 + burst * 19 + i / 31 * 3) % 27 - 13
            real_part[i] = expected_i + baseline_i + offset_i
            imag_part[i] = expected_q + baseline_q + offset_q
        }
        mut mean_i := 0
        mut mean_q := 0
        for pilot in 0 .. 32 {
            mean_i += real_part[pilot] + 54
            mean_q += imag_part[pilot] - 54
        }
        mean_i /= 32
        mean_q /= 32
        for i in 32 .. real_part.len {
            measured_i := real_part[i] - mean_i
            measured_q := imag_part[i] - mean_q
            mut best := 99999
            mut label := 0
            for symbol in 0 .. 16 {
                dx := measured_i - (36 * (symbol % 4) - 54)
                dy := measured_q - (36 * (symbol / 4) - 54)
                distance := dx * dx + dy * dy
                if distance < best {
                    best = distance
                    label = symbol
                }
            }
            digest = (digest * 31 + label * 7 + best % 101) % 16777213
        }
    }
    return digest
}
