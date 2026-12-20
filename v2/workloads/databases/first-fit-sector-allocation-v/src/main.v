module main

__global (
    occupied []int
    origins []int
    lengths []int
)

@[export: 'benchmark']
fn benchmark() int {
    if occupied.len == 0 {
        occupied = []int{len: 640, init: 0}
        origins = []int{len: 71, init: 0}
        lengths = []int{len: 71, init: 0}
    }
    mut digest := 17
    for volume in 0 .. 31 {
        for i in 0 .. occupied.len {
            occupied[i] = 0
        }
        for handle in 0 .. lengths.len {
            lengths[handle] = 0
        }
        for event in 0 .. 1196 {
            handle := (event * 19 + event / 71 * 17 + volume * 11) % lengths.len
            for sector in origins[handle] .. origins[handle] + lengths[handle] {
                occupied[sector] = 0
            }
            lengths[handle] = 0
            if (event + volume * 7) % 11 < 3 {
                digest = (digest * 31 + handle + 1) % 16777213
                continue
            }
            span := 2 + (event * 31 + volume * 19 + event / 59 * 7) % 33
            mut free := 0
            mut start := -1
            for sector in 0 .. occupied.len {
                if occupied[sector] == 0 {
                    free++
                    if free == span {
                        start = sector - span + 1
                        break
                    }
                } else {
                    free = 0
                }
            }
            if start >= 0 {
                origins[handle] = start
                lengths[handle] = span
                for sector in start .. start + span {
                    occupied[sector] = 1
                }
            }
            digest = (digest * 31 + 7 * (start + 1) + 13 * span + handle) % 16777213
        }
    }
    return digest
}
