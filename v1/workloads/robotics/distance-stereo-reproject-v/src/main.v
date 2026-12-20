module main

__global (
    disparity []int
    depth []int
)

@[export: 'benchmark']
fn benchmark() int {
    if disparity.len == 0 {
        disparity = []int{len: 64 * 24, init: 0}
        depth = []int{len: 64 * 24, init: 0}
    }
    mut digest := 17
    for capture in 0 .. 49 {
        for i in 0 .. disparity.len {
            x := i % 64
            y := i / 64
            missing := (x * 13 + y * 17 + capture * 5) % 19 < 2
            disparity[i] = if missing { 0 } else { 16 + (x * 9 + y * 29 + capture * 31) % 71 }
        }
        for y in 0 .. 24 {
            for x in 0 .. 64 {
                i := y * 64 + x
                mut distance := disparity[i]
                if distance == 0 && x > 0 && x < 63 {
                    left := disparity[i - 1]
                    right := disparity[i + 1]
                    if left > 0 && right > 0 && left - right < 24 && right - left < 24 {
                        distance = (left + right + 1) / 2
                    }
                }
                if distance == 0 {
                    depth[i] = 0
                } else {
                    depth[i] = (92160 + distance / 2) / distance
                }
            }
        }
        for i in 0 .. depth.len {
            if depth[i] != 0 {
                lateral := (i % 64 - 32) * depth[i] / 384
                dig := depth[i] + lateral + 1
                digest = (digest * 31 + dig) % 16777213
            }
        }
    }
    return digest
}
