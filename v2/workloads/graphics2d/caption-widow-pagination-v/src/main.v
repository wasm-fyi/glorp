module main

__global (
    page_lines []int
)

@[export: 'benchmark']
fn benchmark() int {
    if page_lines.len == 0 {
        page_lines = []int{len: 256, init: 0}
    }
    mut digest := 17
    for chapter in 0 .. 47 {
        mut page := 0
        mut occupied := 0
        max_lines := 29 + chapter % 12
        for paragraph in 0 .. 150 {
            mut lines := 2 + (paragraph * 17 + paragraph / 7 * 29 + chapter * 17) % 52
            for lines > 0 {
                left := max_lines - occupied
                if left < 2 {
                    page_lines[page] = occupied
                    page++
                    occupied = 0
                    continue
                }
                if lines <= left {
                    occupied += lines
                    lines = 0
                } else {
                    take := if lines - left == 1 { left - 1 } else { left }
                    if take >= 2 {
                        occupied += take
                        lines -= take
                    }
                    page_lines[page] = occupied
                    page++
                    occupied = 0
                }
            }
            if occupied > 0 && occupied < max_lines {
                occupied++
            }
        }
        page_lines[page] = occupied
        for index in 0 .. page + 1 {
            digest = (digest * 31 + 13 * page_lines[index] + index) % 16777213
        }
    }
    return digest
}
