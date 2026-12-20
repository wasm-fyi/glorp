module main

__global (
    stock []int
    pipeline []int
    estimate []int
    pending []int
)

@[export: 'benchmark']
fn benchmark() int {
    if stock.len == 0 {
        stock = []int{len: 32, init: 0}
        pipeline = []int{len: 32 * 12, init: 0}
        estimate = []int{len: 32, init: 0}
        pending = []int{len: 32, init: 0}
    }
    mut digest := 17
    for scenario in 0 .. 53 {
        for i in 0 .. pipeline.len {
            pipeline[i] = 0
        }
        for part in 0 .. stock.len {
            stock[part] = 51 + (part * 7 + scenario * 31) % 63
            estimate[part] = 96
            pending[part] = 0
        }
        for day in 0 .. 138 {
            for part in 0 .. stock.len {
                open := part * 12 + day % 12
                arriving := pipeline[open]
                stock[part] += arriving
                pending[part] -= arriving
                pipeline[open] = 0
                rush := if (day + part * 3 + scenario) % 37 < 4 { 15 } else { 0 }
                demand := (day * 11 + part * 19 + scenario * 7 + day / 13 * 17) % 21 + rush
                provided := if stock[part] < demand { stock[part] } else { demand }
                stock[part] -= provided
                estimate[part] = (7 * estimate[part] + demand * 8) / 8
                lead := 2 + (day / 13 + part * 3 + scenario) % 9
                safety := 10 + part % 11
                target := estimate[part] * (lead + 2) / 8 + safety
                position := stock[part] + pending[part]
                if position < target {
                    packs := (target - position + 7) / 8
                    units := packs * 8
                    slot := part * 12 + (day + lead) % 12
                    pipeline[slot] += units
                    pending[part] += units
                    digest = (digest * 31 + 7 * units + day) % 16777213
                }
                digest = (digest * 31 + 17 * (demand - provided) + stock[part] + part) % 16777213
            }
        }
    }
    return digest
}
