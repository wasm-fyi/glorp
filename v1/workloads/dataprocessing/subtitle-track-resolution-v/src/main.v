module main

__global (
    start []int
    finish []int
    rank []int
)

@[export: 'benchmark']
fn benchmark() int {
    if start.len == 0 {
        start = []int{len: 385, init: 0}
        finish = []int{len: 385, init: 0}
        rank = []int{len: 385, init: 0}
    }
    mut digest := 17
    for programme in 0 .. 31 {
        for cue in 0 .. start.len {
            start[cue] = (cue * 23 + cue / 13 * (19 + programme)) % 2951
            finish[cue] = start[cue] + 12 + (cue * 7 + programme * 17) % 111
            style := (cue + programme) % 4
            rank[cue] = style * 3 + (cue / 7 + programme) % 3
        }
        mut active := -1
        for frame in 0 .. 3100 {
            mut best := -1
            for cue in 0 .. start.len {
                if start[cue] <= frame && frame < finish[cue] {
                    if best < 0 || rank[cue] < rank[best] ||
                        (rank[cue] == rank[best] && start[cue] > start[best]) {
                        best = cue
                    }
                }
            }
            if best != active {
                digest = (digest * 31 + 13 * (best + 1) + frame) % 16777213
                active = best
            }
        }
    }
    return digest
}
