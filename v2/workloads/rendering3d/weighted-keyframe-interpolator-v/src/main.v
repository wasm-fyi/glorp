module main

__global (
    position []int
    tangent []int
)

@[export: 'benchmark']
fn benchmark() int {
    if position.len == 0 {
        position = []int{len: 17 * 6, init: 0}
        tangent = []int{len: 17 * 6, init: 0}
    }
    mut digest := 17
    for clip in 0 .. 43 {
        for track in 0 .. 6 {
            for key in 0 .. 17 {
                i := track * 17 + key
                position[i] = (key * 43 + clip * 17 + track * 51 + key / 3 * 29) % 271 - 130
                tangent[i] = (key * 11 + track * 13 + clip * 17) % 57 - 28
            }
        }
        for frame in 0 .. 704 {
            elapsed := frame * 11 % 704
            key := elapsed / 44
            t := elapsed % 44
            a := t * t * (2 * t - 3 * 44) + 44 * 44 * 44
            b := t * (t - 44) * (t - 44)
            c := t * t * (3 * 44 - 2 * t)
            d := t * t * (t - 44)
            for track in 0 .. 6 {
                index := track * 17 + key
                value := (a * position[index] + b * tangent[index] +
                    c * position[index + 1] + d * tangent[index + 1]) / (44 * 44 * 44)
                digest = (digest * 31 + value + 184 + 11 * track) % 16777213
            }
        }
    }
    return digest
}
