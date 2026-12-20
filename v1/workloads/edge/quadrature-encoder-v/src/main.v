module main

__global (
    readings []int
)

fn gray(index int) int {
    return match index % 4 {
        0 { 0 }
        1 { 1 }
        2 { 3 }
        else { 2 }
    }
}

fn phase(state int) int {
    return match state {
        0 { 0 }
        1 { 1 }
        3 { 2 }
        else { 3 }
    }
}

@[export: 'benchmark']
fn benchmark() int {
    if readings.len == 0 {
        readings = []int{len: 1536, init: 0}
    }
    mut position := 4096
    for tick in 0 .. readings.len {
        if tick % 93 < 49 {
            position++
        } else {
            position--
        }
        mut observed := position
        if tick % 43 == 11 {
            observed -= 1
        } else if tick % 107 == 29 {
            observed += 1
        }
        readings[tick] = gray(observed)
    }

    mut previous := 0
    mut count := 4096
    mut invalid := 0
    mut digest := 17
    for tick in 0 .. readings.len {
        next := phase(readings[tick])
        difference := (next - previous + 4) % 4
        if difference == 1 {
            count++
        } else if difference == 3 {
            count--
        } else if difference == 2 {
            invalid++
        }
        if tick % 13 == 0 {
            digest = (digest * 31 + count + invalid * 3) % 16777213
        }
        previous = next
    }
    return (digest * 31 + count + invalid * 7) % 16777213
}
