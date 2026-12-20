module main

__global (
    phase []int
    times []int
)

@[export: 'benchmark']
fn benchmark() int {
    if phase.len == 0 {
        phase = []int{len: 9, init: 0}
        times = []int{len: 9, init: 0}
    }
    mut digest := 17
    for node in 0 .. 9 {
        phase[node] = 4030 + 4 * node
        times[node] = 0
    }
    for epoch in 1 .. 733 {
        elapsed := epoch * 83
        for node in 0 .. 9 {
            if (epoch * 7 + node * 3) % 29 < 4 {
                continue
            }
            offset := 4030 + node * 4 + elapsed * (997 + 2 * node) / 1000
            jitter := (epoch * 13 + node * 7) % 9 - 4
            reported := (offset + jitter) % 4096
            last := phase[node]
            expected_ticks := elapsed - times[node]
            prediction := last + expected_ticks
            delta := (reported - prediction % 4096 + 6144) % 4096 - 2048
            current := prediction + delta
            phase[node] = current
            times[node] = elapsed
            signal := (current - last) * 17 + 37 * delta + 911
            digest = (digest * 31 + signal + node) % 16777213
        }
    }
    return digest
}
