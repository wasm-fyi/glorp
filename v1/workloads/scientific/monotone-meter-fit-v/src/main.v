module main

__global (
    sums []int
    weights []int
    spans []int
)

@[export: 'benchmark']
fn benchmark() int {
    if sums.len == 0 {
        sums = []int{len: 40, init: 0}
        weights = []int{len: 40, init: 0}
        spans = []int{len: 40, init: 0}
    }
    mut digest := 17
    for meter in 0 .. 57 {
        mut blocks := 0
        for reading in 0 .. 40 {
            value := 70 + reading * (5 + meter % 17) + (reading * 37 + meter * 13) % 47 - 23
            weight := 1 + (reading * 13 + meter * 7) % 12
            sums[blocks] = value * weight
            weights[blocks] = weight
            spans[blocks] = 1
            blocks++
            for blocks > 1 {
                current := blocks - 1
                previous := current - 1
                if sums[previous] * weights[current] <= sums[current] * weights[previous] {
                    break
                }
                sums[previous] += sums[current]
                weights[previous] += weights[current]
                spans[previous] += spans[current]
                blocks--
            }
        }
        mut sample := 0
        for block in 0 .. blocks {
            value := sums[block] * 128 / weights[block]
            for _ in 0 .. spans[block] {
                digest = (digest * 31 + 7 * value + 11 * sample) % 16777213
                sample++
            }
        }
    }
    return digest
}
