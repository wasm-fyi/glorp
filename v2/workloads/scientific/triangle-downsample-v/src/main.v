module main

__global (
    values []int
)

@[export: 'benchmark']
fn benchmark() int {
    if values.len == 0 {
        values = []int{len: 1155, init: 0}
    }
    mut digest := 17
    for track in 0 .. 41 {
        for sample in 0 .. values.len {
            period := (sample + track * 7) % 89
            triangle := if period < 44 { period } else { 88 - period }
            spike := if sample % 79 == track { 800 } else { 0 }
            values[sample] = triangle * 23 + (sample / 61 * 7 + track) % 29 + spike
        }
        mut anchor := 0
        for bucket in 0 .. 64 {
            start := 1 + bucket * 18
            next_bucket := start + 18
            mut mean_x := 0
            mut mean_y := 0
            mut samples := 0
            for i in next_bucket .. next_bucket + 18 {
                if i < values.len {
                    mean_x += i
                    mean_y += values[i]
                    samples++
                }
            }
            mut best := start
            mut best_area := -1
            for i in start .. next_bucket {
                signed_area := (i - anchor) * (mean_y - samples * values[anchor]) -
                    (values[i] - values[anchor]) * (mean_x - samples * anchor)
                area := if signed_area < 0 { -signed_area } else { signed_area }
                if area > best_area {
                    best = i
                    best_area = area
                }
            }
            digest = (digest * 31 + best * 7 + values[best]) % 16777213
            anchor = best
        }
    }
    return digest
}
