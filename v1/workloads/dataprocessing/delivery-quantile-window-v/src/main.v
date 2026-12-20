module main

__global (
    buckets []int
    recent []int
)

fn index_change(value int, delta int) {
    mut index := value + 1
    for index < buckets.len {
        buckets[index] += delta
        index += index & -index
    }
}

fn select_rank(target int) int {
    mut total := 0
    mut found := 0
    mut step := 128
    for step > 0 {
        position := found + step
        if position < buckets.len && total + buckets[position] < target {
            found = position
            total += buckets[position]
        }
        step /= 2
    }
    return found
}

@[export: 'benchmark']
fn benchmark() int {
    if buckets.len == 0 {
        buckets = []int{len: 257, init: 0}
        recent = []int{len: 91, init: 0}
    }
    mut digest := 17
    for route in 0 .. 31 {
        for index in 0 .. buckets.len {
            buckets[index] = 0
        }
        for delivery in 0 .. 2700 {
            slot := delivery % recent.len
            if delivery >= recent.len {
                index_change(recent[slot], -1)
            }
            waiting := (route * 7 + delivery / 19 * 13 + delivery * 31) % 83 +
                if delivery % 37 < 9 { 87 } else { 0 }
            recent[slot] = waiting
            index_change(waiting, 1)
            if delivery >= recent.len - 1 && delivery % 11 == 0 {
                percentile := select_rank(82)
                median := select_rank(46)
                digest = (digest * 31 + 19 * percentile + 3 * median) % 16777213
            }
        }
    }
    return digest
}
