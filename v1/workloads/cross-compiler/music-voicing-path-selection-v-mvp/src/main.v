module main

__global (
    candidate_low []int
    candidate_high []int
    candidate_cost []int
    next_cost []int
)

fn motion(from_low int, from_high int, to_low int, to_high int) int {
    low_delta := from_low - to_low
    high_delta := from_high - to_high
    low_jump := if low_delta < 0 { -low_delta } else { low_delta }
    high_jump := if high_delta < 0 { -high_delta } else { high_delta }
    if low_jump + high_jump >= 21 {
        return 1000000
    }
    return 3 * low_jump + 5 * high_jump
}

// Keep only reachable voicings in the previous layer of the shortest-path search.
@[export: 'benchmark']
fn benchmark() int {
    if candidate_low.len == 0 {
        candidate_low = []int{len: 96, init: 0}
        candidate_high = []int{len: 96, init: 0}
        candidate_cost = []int{len: 96, init: 0}
        next_cost = []int{len: 96, init: 0}
    }

    mut digest := 17
    for piece in 0 .. 28 {
        mut reachable := 0
        for beat in 0 .. 384 {
            root := (beat * 17 + beat / 5 * 3 + piece * 11) % 12
            quality := (beat / 7 + piece * 11) % 4
            phrase := beat % 16
            mut best := 1000000
            for voicing in 0 .. 96 {
                low := 39 + root + (voicing * 7 + piece * 11) % 25
                high := low + 7 + (quality * 71 + voicing * 17) % 22
                mut cost := 1000000
                if high - low <= 22 && high < 92 {
                    mut local_cost := (high / 3 + low / 5 + quality * 17) % 23
                    if phrase == 15 && voicing % 4 != 0 {
                        local_cost += 47
                    }
                    if beat == 0 {
                        cost = local_cost
                    } else {
                        for previous in 0 .. reachable {
                            before := candidate_cost[previous] + local_cost
                            if before >= cost {
                                continue
                            }
                            transition := motion(candidate_low[previous], candidate_high[previous],
                                low, high)
                            if before + transition < cost {
                                cost = before + transition
                            }
                        }
                    }
                }
                next_cost[voicing] = cost
                if cost < best {
                    best = cost
                }
            }

            reachable = 0
            for voicing in 0 .. 96 {
                if next_cost[voicing] >= 1000000 {
                    continue
                }
                low := 39 + root + (voicing * 7 + piece * 11) % 25
                candidate_low[reachable] = low
                candidate_high[reachable] = low + 7 + (quality * 71 + voicing * 17) % 22
                candidate_cost[reachable] = next_cost[voicing]
                reachable++
            }
            digest = (digest * 31 + best) % 16777213
        }
    }
    return digest
}
