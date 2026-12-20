module main

__global (
    previous []int
    current []int
)

@[export: 'benchmark']
fn benchmark() int {
    if previous.len == 0 {
        previous = []int{len: 65, init: 0}
        current = []int{len: 65, init: 0}
    }
    infinity := 1000000
    mut digest := 17
    for sensor in 0 .. 91 {
        for j in 0 .. previous.len {
            previous[j] = infinity
        }
        previous[0] = 0
        for i in 1 .. 65 {
            for j in 0 .. current.len {
                current[j] = infinity
            }
            first := if i > 9 { i - 9 } else { 1 }
            last := if i < 55 { i + 9 } else { 64 }
            position_a := i + (sensor % 7)
            a := (position_a * 13 + position_a / 9 * 17 + sensor * 31) % 97
            for j in first .. last + 1 {
                position_b := j + (sensor + j / 13) % 7
                b := (position_b * 13 + position_b / 9 * 17 + sensor * 31) % 97
                best := previous[j - 1]
                mut cost := best
                if previous[j] + 5 < cost {
                    cost = previous[j] + 5
                }
                if current[j - 1] + 5 < cost {
                    cost = current[j - 1] + 5
                }
                difference := if a >= b { a - b } else { b - a }
                current[j] = cost + difference
            }
            for j in 0 .. previous.len {
                previous[j] = current[j]
            }
        }
        digest = (digest * 31 + 11 * previous[64] + sensor) % 16777213
    }
    return digest
}
