module main

__global (
    remaining []int
    due []int
)

@[export: 'benchmark']
fn benchmark() int {
    if remaining.len == 0 {
        remaining = []int{len: 384, init: 0}
        due = []int{len: 384, init: 0}
    }
    mut issued := 0
    mut completed := 0
    mut expired := 0
    mut digest := 17
    for tick in 0 .. 980 {
        if tick < 900 && tick % 7 < 2 {
            bursts := if tick % 47 < 4 { 2 } else { 1 }
            for lane in 0 .. bursts {
                remaining[issued] = 1 + (tick * 13 + lane * 3) % 7
                due[issued] = tick + 5 + (tick * 17 + lane * 11) % 46
                issued++
            }
        }
        mut job := -1
        for i in 0 .. issued {
            if remaining[i] > 0 {
                if due[i] < tick {
                    remaining[i] = 0
                    expired++
                } else if job < 0 || due[i] < due[job] {
                    job = i
                }
            }
        }
        if job >= 0 {
            remaining[job]--
            if remaining[job] == 0 {
                completed++
                digest = (digest * 31 + job * 13 + tick) % 16777213
            }
        }
    }
    return (digest * 31 + completed * 17 + expired * 43) % 16777213
}
