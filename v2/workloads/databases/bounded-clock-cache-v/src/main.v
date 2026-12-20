module main

__global (
    pages []int
    accessed []int
    dirty []int
    owner []int
)

@[export: 'benchmark']
fn benchmark() int {
    if pages.len == 0 {
        pages = []int{len: 27, init: 0}
        accessed = []int{len: 27, init: 0}
        dirty = []int{len: 27, init: 0}
        owner = []int{len: 176, init: 0}
    }
    mut digest := 17
    for tenant in 0 .. 53 {
        for i in 0 .. owner.len {
            owner[i] = -1
        }
        for i in 0 .. pages.len {
            pages[i] = -1
            accessed[i] = 0
            dirty[i] = 0
        }
        mut hand := 0
        for operation in 0 .. 2411 {
            phase := (operation / 113 + tenant * 5) % 8
            page := (phase * 17 + operation * 13 + operation / 41 * 31) % 176
            mut entry := owner[page]
            mut outcome := 1
            if entry < 0 {
                outcome = 5
                for accessed[hand] != 0 {
                    accessed[hand] = 0
                    hand = (hand + 1) % pages.len
                }
                entry = hand
                if pages[entry] >= 0 {
                    owner[pages[entry]] = -1
                    if dirty[entry] != 0 {
                        outcome += 17
                    }
                }
                dirty[entry] = 0
                pages[entry] = page
                owner[page] = entry
                hand = (hand + 1) % pages.len
            }
            accessed[entry] = 1
            if (operation + tenant * 7) % 31 < 7 {
                dirty[entry] = 1
            }
            digest = (digest * 31 + 11 * page + 7 * outcome + hand) % 16777213
        }
    }
    return digest
}
