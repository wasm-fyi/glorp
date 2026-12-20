module main

struct Shipment {
    pallets int
    deadline int
    priority int
}

fn shipment(index int) Shipment {
    return match index {
        0 { Shipment{12, 30, 8} }
        1 { Shipment{9, 13, 15} }
        2 { Shipment{18, 30, 21} }
        3 { Shipment{15, 26, 17} }
        4 { Shipment{21, 49, 19} }
        else { Shipment{17, 42, 28} }
    }
}

// Find the best set of deliveries that fit before their individual deadlines.
fn best(index int, loaded int) int {
    if index == 6 {
        return 0
    }
    candidate := shipment(index)
    skipped := best(index + 1, loaded)
    end := loaded + candidate.pallets
    if end > candidate.deadline {
        return skipped
    }
    accepted := candidate.priority + best(index + 1, end)
    return if accepted > skipped { accepted } else { skipped }
}

@[export: 'benchmark']
fn benchmark() int {
    return best(0, 0)
}
