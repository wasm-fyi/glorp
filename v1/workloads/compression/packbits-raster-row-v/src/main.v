module main

__global (
    scan []int
    packed []int
)

fn run_at(start int) int {
    mut length := 1
    for length < 128 && start + length < scan.len && scan[start] == scan[start + length] {
        length++
    }
    return length
}

@[export: 'benchmark']
fn benchmark() int {
    if scan.len == 0 {
        scan = []int{len: 510, init: 0}
        packed = []int{len: 1024, init: 0}
    }
    mut digest := 17
    for row in 0 .. 131 {
        for pixel in 0 .. scan.len {
            band := (pixel / 37 + row * 3) % 7
            scan[pixel] = if band < 4 {
                (band * 39 + row / 9) % 256
            } else {
                (pixel * 13 + row * 29 + pixel / 3) % 256
            }
        }
        mut source := 0
        mut encoded := 0
        for source < scan.len {
            repeated := run_at(source)
            if repeated >= 3 {
                packed[encoded] = 257 - repeated
                packed[encoded + 1] = scan[source]
                encoded += 2
                source += repeated
            } else {
                mut literals := 0
                for literals < 128 && source + literals < scan.len && run_at(source + literals) < 3 {
                    literals++
                }
                packed[encoded] = literals - 1
                encoded++
                for i in 0 .. literals {
                    packed[encoded + i] = scan[source + i]
                }
                encoded += literals
                source += literals
            }
        }

        mut consumed := 0
        mut decoded := 0
        for consumed < encoded {
            header := packed[consumed]
            consumed++
            if header >= 129 {
                for _ in 0 .. (257 - header) {
                    value := packed[consumed]
                    if scan[decoded] != value {
                        return -1
                    }
                    digest = (digest * 31 + value + decoded % 17) % 16777213
                    decoded++
                }
                consumed++
            } else {
                for _ in 0 .. (header + 1) {
                    value := packed[consumed]
                    if scan[decoded] != value {
                        return -1
                    }
                    digest = (digest * 31 + value + decoded % 17) % 16777213
                    consumed++
                    decoded++
                }
            }
        }
        digest = (digest * 31 + encoded * 7 + decoded) % 16777213
    }
    return digest
}
