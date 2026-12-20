module main

__global (
    assigned []int
    explored []int
    links []int
)

fn augment(item int, tag int) bool {
    for crate in 0 .. 9 {
        if links[item * 9 + crate] == 0 || explored[crate] == tag {
            continue
        }
        explored[crate] = tag
        before := assigned[crate]
        if before == -1 || augment(before, tag) {
            assigned[crate] = item
            return true
        }
    }
    return false
}

@[export: 'benchmark']
fn benchmark() int {
    if links.len == 0 {
        links = []int{len: 12 * 9, init: 0}
        assigned = []int{len: 9, init: 0}
        explored = []int{len: 9, init: 0}
    }
    mut digest := 17
    for load in 0 .. 628 {
        for crate in 0 .. 9 {
            assigned[crate] = -1
            explored[crate] = 0
        }
        for item in 0 .. 12 {
            for crate in 0 .. 9 {
                compatible := (item * 7 + crate * 19 + load * 3 + item * crate) % 43 <
                    6 + (load / 31 + crate) % 12
                links[item * 9 + crate] = if compatible { 1 } else { 0 }
            }
        }
        mut placed := 0
        for item in 0 .. 12 {
            if augment(item, item + 1) {
                placed++
            }
            digest = (digest * 31 + 7 * placed + item) % 16777213
        }
    }
    return digest
}
