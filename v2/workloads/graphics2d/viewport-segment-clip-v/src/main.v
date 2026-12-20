module main

__global (
    endpoints []int
)

fn clip(x0 int, y0 int, x1 int, y1 int) int {
    dx := x1 - x0
    dy := y1 - y0
    mut lower_n := 0
    mut lower_d := 1
    mut upper_n := 1
    mut upper_d := 1
    for edge in 0 .. 4 {
        mut direction := 0
        mut capacity := 0
        match edge {
            0 { direction = -dx
                capacity = x0 }
            1 { direction = dx
                capacity = 191 - x0 }
            2 { direction = -dy
                capacity = y0 }
            else { direction = dy
                capacity = 127 - y0 }
        }
        if direction == 0 {
            if capacity < 0 {
                return 0
            }
            continue
        }
        if direction < 0 {
            divisor := -direction
            numerator := -capacity
            if numerator * lower_d > lower_n * divisor {
                lower_n = numerator
                lower_d = divisor
            }
        } else if capacity * upper_d < upper_n * direction {
            upper_n = capacity
            upper_d = direction
        }
    }
    if lower_n * upper_d > upper_n * lower_d {
        return 0
    }
    ax := (x0 * lower_d + dx * lower_n) / lower_d
    ay := (y0 * lower_d + dy * lower_n) / lower_d
    bx := (x0 * upper_d + dx * upper_n) / upper_d
    by := (y0 * upper_d + dy * upper_n) / upper_d
    return 1 + 13 * ax + 17 * ay + 23 * bx + 31 * by
}

@[export: 'benchmark']
fn benchmark() int {
    if endpoints.len == 0 {
        endpoints = []int{len: 1920, init: 0}
    }
    mut digest := 17
    for view in 0 .. 63 {
        for line in 0 .. endpoints.len / 4 {
            offset := line * 4
            endpoints[offset] = (line * 61 + view * 17 + line / 37 * 11) % 339 - 76
            endpoints[offset + 1] = (line * 19 + view * 31) % 281 - 70
            endpoints[offset + 2] = (line * 23 + view * 47 + line / 17 * 3) % 340 - 75
            endpoints[offset + 3] = (line * 53 + view * 11) % 278 - 67
        }
        for line in 0 .. endpoints.len / 4 {
            offset := line * 4
            measured := clip(endpoints[offset], endpoints[offset + 1],
                endpoints[offset + 2], endpoints[offset + 3])
            digest = (digest * 31 + measured + line % 11) % 16777213
        }
    }
    return digest
}
