module main

__global (
    quantity []int
    expiry []int
    item []int
)

@[export: 'benchmark']
fn benchmark() int {
    if quantity.len == 0 {
        quantity = []int{len: 128, init: 0}
        expiry = []int{len: 128, init: 0}
        item = []int{len: 128, init: 0}
    }
    mut digest := 17
    for shipment in 0 .. 43 {
        mut issued := 0
        mut spoiled := 0
        for day in 0 .. 76 {
            if day < 65 && day % 4 != 3 {
                loads := if (day + shipment) % 7 < 2 { 2 } else { 1 }
                for lane in 0 .. loads {
                    quantity[issued] = 5 + (day * 7 + lane * 13 + shipment * 3) % 29
                    expiry[issued] = day + 2 + (day * 11 + lane * 7 + shipment * 17) % 12
                    item[issued] = (day * 3 + lane * 7 + shipment) % 5
                    issued++
                }
            }
            for lot in 0 .. issued {
                if expiry[lot] < day && quantity[lot] > 0 {
                    spoiled += quantity[lot]
                    quantity[lot] = 0
                }
            }
            product := (day * 3 + day / 9 + shipment * 7) % 5
            asked := (day * 31 + shipment * 11) % 23
            mut requested := asked
            for requested > 0 {
                mut candidate := -1
                for lot in 0 .. issued {
                    if item[lot] == product && quantity[lot] > 0 {
                        if candidate < 0 || expiry[lot] < expiry[candidate] {
                            candidate = lot
                        }
                    }
                }
                if candidate < 0 {
                    break
                }
                used := if quantity[candidate] > requested { requested } else { quantity[candidate] }
                quantity[candidate] -= used
                requested -= used
                digest = (digest * 31 + 7 * candidate + used * 3 + 11 * product) % 16777213
            }
            digest = (digest * 31 + requested * 27 + spoiled + day) % 16777213
        }
    }
    return digest
}
