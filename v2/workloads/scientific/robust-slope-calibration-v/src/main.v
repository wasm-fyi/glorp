module main

__global (
    readings []int
    votes []int
    intercepts []int
)

@[export: 'benchmark']
fn benchmark() int {
    if votes.len == 0 {
        readings = []int{len: 49, init: 0}
        votes = []int{len: 401, init: 0}
        intercepts = []int{len: 49, init: 0}
    }
    mut digest := 17
    for unit in 0 .. 119 {
        for index in 0 .. votes.len {
            votes[index] = 0
        }
        for reading in 0 .. readings.len {
            trim := if (reading * 7 + unit) % 41 < 6 { 91 + unit % 17 } else { 0 }
            readings[reading] = 71 + (unit + 9) % 44 +
                reading * (9 + unit % 53) / 8 + (reading * 31 + unit * 19) % 23 - 11 + trim
        }
        mut population := 0
        for left in 0 .. readings.len {
            for right in left + 1 .. readings.len {
                distance := right - left
                if distance < 4 {
                    continue
                }
                slope := 8 * (readings[right] - readings[left]) / distance
                limited := if slope < -200 { -200 } else if slope > 200 { 200 } else { slope }
                votes[limited + 200]++
                population++
            }
        }
        median := (population + 1) / 2
        mut rank := 0
        mut fitted := 0
        for slot in 0 .. votes.len {
            rank += votes[slot]
            if rank >= median {
                fitted = slot - 200
                break
            }
        }
        for i in 0 .. readings.len {
            estimate := readings[i] - fitted * i / 8
            mut place := i
            for place > 0 && intercepts[place - 1] > estimate {
                intercepts[place] = intercepts[place - 1]
                place--
            }
            intercepts[place] = estimate
        }
        offset := intercepts[24]
        mut residual := 0
        for i in 0 .. readings.len {
            error := readings[i] - offset - fitted * i / 8
            residual += if error < 0 { -error } else { error }
        }
        digest = (digest * 31 + 11 * (fitted + 200) + 17 * (offset + 1000) + residual) % 16777213
    }
    return digest
}
