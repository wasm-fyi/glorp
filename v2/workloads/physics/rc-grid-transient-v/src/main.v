module main

__global (
    voltage []int
    next_voltage []int
)

@[export: 'benchmark']
fn benchmark() int {
    if voltage.len == 0 {
        voltage = []int{len: 156, init: 0}
        next_voltage = []int{len: 156, init: 0}
    }
    mut digest := 17
    for board in 0 .. 53 {
        for node in 0 .. voltage.len {
            voltage[node] = 0
        }
        for tick in 0 .. 152 {
            supply := if tick % 41 < 26 { 950 + board * 17 } else { 140 + board * 3 }
            for node in 0 .. voltage.len {
                row := node / 13
                column := node % 13
                nv := voltage[node]
                left := if column == 0 { supply } else { voltage[node - 1] }
                right := if column == 12 { 0 } else { voltage[node + 1] }
                up := if row == 0 { nv } else { voltage[node - 13] }
                down := if row == 11 { nv } else { voltage[node + 13] }
                lateral := 1 + (node * 7 + board) % 3
                vertical := 1 + (node * 17 + board * 13) % 3
                capacitance := 15 + (board * 19 + node * 5) % 21
                divisor := capacitance + 2 * lateral + 2 * vertical
                next_voltage[node] = (capacitance * nv + lateral * (left + right) +
                    vertical * (up + down)) / divisor
            }
            for node in 0 .. voltage.len {
                voltage[node] = next_voltage[node]
            }
            if tick % 7 == 0 {
                drop := voltage[36] + voltage[75] * 2 + voltage[91] * 3 + voltage[142] * 5
                digest = (digest * 31 + 17 * drop + tick) % 16777213
            }
        }
    }
    return digest
}
