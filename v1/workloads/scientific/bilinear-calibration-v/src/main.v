module main

__global (
    correction []int
)

@[export: 'benchmark']
fn benchmark() int {
    if correction.len == 0 {
        correction = []int{len: 8 * 11, init: 0}
    }
    mut digest := 17
    for calibration in 0 .. 28 {
        for temp in 0 .. 8 {
            for effort in 0 .. 11 {
                correction[temp * 11 + effort] =
                    (temp * 17 + effort * effort * 9 + calibration * 7) % 255 - 91
            }
        }
        for observation in 0 .. 3900 {
            effort_coordinate := (observation * 137 + observation / 21 * 17) % 640
            temp_coordinate := (observation * 23 + calibration * 17 + observation / 17 * 3) % 448
            column := effort_coordinate / 64
            row := temp_coordinate / 64
            fx := effort_coordinate % 64
            fy := temp_coordinate % 64
            index := row * 11 + column
            low := correction[index] * (64 - fx) + correction[index + 1] * fx
            high := correction[index + 11] * (64 - fx) + correction[index + 12] * fx
            adjustment := (low * (64 - fy) + high * fy) / 4096
            nominal := effort_coordinate * 21 / 64 + 47
            digest = (digest * 31 + nominal + adjustment + 111) % 16777213
        }
    }
    return digest
}
