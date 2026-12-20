module main

__global (
    tile []int
)

@[export: 'benchmark']
fn benchmark() int {
    if tile.len == 0 {
        tile = []int{len: 48 * 32, init: 0}
    }
    mut digest := 17
    for view in 0 .. 37 {
        for pixel in 0 .. tile.len {
            tile[pixel] = 19 + (pixel % 48 * 3 + pixel / 48 * 11 + view) % 43
        }
        for layer in 0 .. 6 {
            left := (view * 13 + layer * 5) % 44 - 7
            top := (view * 5 + layer * 11) % 36 - 9
            width := 10 + (view + layer * 9) % 21
            height := 8 + (view * 7 + layer * 3) % 18
            for y in 0 .. 32 {
                if y < top || y >= top + height {
                    continue
                }
                for x in 0 .. 48 {
                    if x < left || x >= left + width {
                        continue
                    }
                    distance := (x - left) * 11 + (y - top) * 29
                    alpha := 48 + (distance + layer * 19) % 172
                    luma := 61 + (layer * 41 + distance * 3) % 195
                    pixel := y * 48 + x
                    tile[pixel] = (alpha * luma + (255 - alpha) * tile[pixel] + 127) / 255
                }
            }
        }
        for sample in 0 .. tile.len {
            digest = (digest * 31 + tile[sample] + sample % 67) % 16777213
        }
    }
    return digest
}
