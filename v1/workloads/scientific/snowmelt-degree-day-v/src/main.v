module main

__global (
    snow []int
    frozen []int
)

@[export: 'benchmark']
fn benchmark() int {
    if snow.len == 0 {
        snow = []int{len: 48, init: 0}
        frozen = []int{len: 48, init: 0}
    }
    mut digest := 17
    for year in 0 .. 33 {
        for basin in 0 .. snow.len {
            snow[basin] = 410 + basin * 13
            frozen[basin] = 39
        }
        for day in 0 .. 180 {
            loose_season := day / 6 - 15
            for basin in 0 .. snow.len {
                temp := loose_season + (day * 19 + basin * 13 + year * 17) % 17 - 8 - basin / 11
                rain := (day * 13 + basin * 31 + year * 7 + day / 19 * 11) % 38
                mut surface := 0
                if temp <= 0 {
                    snow[basin] += rain
                    freeze := frozen[basin] - temp
                    frozen[basin] = if freeze > 90 { 90 } else { freeze }
                } else {
                    mut potential := temp * (3 + basin % 4) + rain / 3
                    thaw := if potential > frozen[basin] { frozen[basin] } else { potential }
                    frozen[basin] -= thaw
                    potential -= thaw
                    water := if potential > snow[basin] { snow[basin] } else { potential }
                    snow[basin] -= water
                    surface = water + rain
                }
                if day % 3 == 0 {
                    digest = (digest * 31 + surface * 17 + snow[basin] + frozen[basin] * 3) % 16777213
                }
            }
        }
    }
    return digest
}
