module main

__global (
    seen []int
    high []int
)

@[export: 'benchmark']
fn benchmark() int {
    if seen.len == 0 {
        seen = []int{len: 16 * 48, init: 0}
        high = []int{len: 16, init: 0}
    }
    for i in 0 .. seen.len {
        seen[i] = -1
    }
    for i in 0 .. high.len {
        high[i] = 65515 + i
    }

    mut digest := 17
    for tick in 0 .. 4832 {
        lane := (tick * 13 + tick / 21) % 16
        mut absolute := 65500 + tick / 5 + lane
        if tick % 11 < 3 {
            absolute -= (tick * 9) % 55
        }
        wire := absolute % 65536
        center := high[lane]
        offset := (wire - center % 65536 + 98304) % 65536 - 32768
        sequence := center + offset
        mut status := 1
        if offset <= -48 {
            status = 3
        } else {
            slot := lane * 48 + sequence % 48
            if seen[slot] == sequence {
                status = 2
            } else {
                seen[slot] = sequence
                if sequence > center {
                    high[lane] = sequence
                }
            }
        }
        digest = (digest * 31 + lane * 3 + status * 113 + wire % 149) % 16777213
    }
    return digest
}
