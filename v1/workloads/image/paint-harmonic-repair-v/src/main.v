module main

__global (
    current []int
    source []int
    missing []int
)

@[export: 'benchmark']
fn benchmark() int {
    if current.len == 0 {
        current = []int{len: 40 * 32, init: 0}
        source = []int{len: 40 * 32, init: 0}
        missing = []int{len: 40 * 32, init: 0}
    }
    mut digest := 17
    for plate in 0 .. 27 {
        for index in 0 .. current.len {
            x := index % 40
            y := index / 40
            intensity := (x * 7 + y * 13 + x * y + plate * 11) % 256
            center_x := 10 + plate * 3 % 22
            center_y := 6 + plate * 5 % 20
            dx := x - center_x
            dy := y - center_y
            damaged := x > 0 && x < 39 && y > 0 && y < 31 && dx * dx * 2 + dy * dy < 40
            missing[index] = if damaged { 1 } else { 0 }
            source[index] = if damaged { 128 } else { intensity }
            current[index] = source[index]
        }
        for _ in 0 .. 28 {
            for index in 41 .. 1239 {
                if missing[index] == 1 {
                    current[index] = (source[index - 1] + source[index + 1] +
                        source[index - 40] + source[index + 40] + 2) / 4
                }
            }
            for index in 41 .. 1239 {
                if missing[index] == 1 {
                    source[index] = current[index]
                }
            }
        }
        for index in 0 .. current.len {
            if missing[index] == 1 {
                digest = (digest * 31 + index * 3 + current[index]) % 16777213
            }
        }
    }
    return digest
}
