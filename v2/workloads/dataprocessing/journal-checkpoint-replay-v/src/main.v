module main

__global (
    keys []int
    changes []int
    balances []int
)

@[export: 'benchmark']
fn benchmark() int {
    if keys.len == 0 {
        keys = []int{len: 2112, init: 0}
        changes = []int{len: 2112, init: 0}
        balances = []int{len: 64, init: 0}
    }
    mut digest := 17
    for ledger in 0 .. 41 {
        for key in 0 .. balances.len {
            balances[key] = 0
        }
        for event in 0 .. keys.len {
            keys[event] = (event * 13 + event / 21 * 17 + ledger * 19) % balances.len
            changes[event] = (event * 41 + event / 19 * 7 + ledger * 13) % 79 - 37
        }
        mut applied := 0
        for query in 0 .. 132 {
            checkpoint := (query * 79 + query / 17 * 53 + ledger * 23) % keys.len
            for applied < checkpoint {
                balances[keys[applied]] += changes[applied]
                applied++
            }
            for applied > checkpoint {
                applied--
                balances[keys[applied]] -= changes[applied]
            }
            for i in 0 .. 8 {
                key := (query * 3 + i * 13 + ledger * 7) % balances.len
                digest = (digest * 31 + 11 * key + balances[key] + 50000) % 16777213
            }
        }
    }
    return digest
}
