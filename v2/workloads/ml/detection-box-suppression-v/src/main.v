module main

__global (
    left []int
    top []int
    wide []int
    high []int
    score []int
)

fn overlap(a int, b int) bool {
    lo_x := if left[a] > left[b] { left[a] } else { left[b] }
    lo_y := if top[a] > top[b] { top[a] } else { top[b] }
    edge_a := left[a] + wide[a]
    edge_b := left[b] + wide[b]
    hi_x := if edge_a < edge_b { edge_a } else { edge_b }
    base_a := top[a] + high[a]
    base_b := top[b] + high[b]
    hi_y := if base_a < base_b { base_a } else { base_b }
    if hi_x <= lo_x || hi_y <= lo_y {
        return false
    }
    common := (hi_x - lo_x) * (hi_y - lo_y)
    combined := wide[a] * high[a] + wide[b] * high[b] - common
    return common * 5 > 2 * combined
}

@[export: 'benchmark']
fn benchmark() int {
    if left.len == 0 {
        left = []int{len: 112, init: 0}
        top = []int{len: 112, init: 0}
        wide = []int{len: 112, init: 0}
        high = []int{len: 112, init: 0}
        score = []int{len: 112, init: 0}
    }
    mut digest := 17
    for frame in 0 .. 157 {
        for candidate in 0 .. 112 {
            cluster := candidate % 13
            left[candidate] = (cluster * 71 + frame * 17) % 190 + candidate / 13 * 2
            top[candidate] = (cluster * 29 + frame * 41) % 128 + candidate / 13 * 3
            wide[candidate] = 17 + (candidate * 11 + frame * 7) % 33
            high[candidate] = 15 + (candidate * 13 + frame * 17) % 34
            score[candidate] = 1 + (candidate * 29 + frame * 31 + candidate / 11 * 19) % 1000
        }
        for _ in 0 .. 112 {
            mut winner := -1
            mut best := 0
            for candidate in 0 .. 112 {
                if score[candidate] > best {
                    best = score[candidate]
                    winner = candidate
                }
            }
            if winner < 0 {
                break
            }
            digest = (digest * 31 + 3 * winner + 7 * best) % 16777213
            score[winner] = 0
            for candidate in 0 .. 112 {
                if score[candidate] > 0 && overlap(winner, candidate) {
                    score[candidate] = 0
                }
            }
        }
    }
    return digest
}
