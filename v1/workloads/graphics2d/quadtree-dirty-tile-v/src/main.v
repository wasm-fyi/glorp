module main

__global (
    generation []int
    dirty []int
)

@[export: 'benchmark']
fn benchmark() int {
    if generation.len == 0 {
        generation = []int{len: 64 * 64, init: 0}
        dirty = []int{len: 1365, init: 0}
    }
    mut digest := 17
    for scene in 0 .. 29 {
        for i in 0 .. generation.len {
            generation[i] = 0
        }
        for frame in 1 .. 87 {
            for change in 0 .. 42 {
                x := (change * 71 + frame * 17 + scene * 31) % 64
                y := (change * 11 + frame * 41 + scene * 23) % 64
                if generation[y * 64 + x] == frame {
                    continue
                }
                generation[y * 64 + x] = frame
                mut side := 32
                mut base := 0
                mut row := y / 2
                mut col := x / 2
                for side > 0 {
                    dirty[base + row * side + col] = frame + scene * 87
                    base += side * side
                    side /= 2
                    row /= 2
                    col /= 2
                }
            }
            mut total := 0
            for i in 0 .. dirty.len {
                if dirty[i] == frame + scene * 87 {
                    total += 1 + i % 31
                }
            }
            digest = (digest * 31 + 13 * total + frame) % 16777213
        }
    }
    return digest
}
