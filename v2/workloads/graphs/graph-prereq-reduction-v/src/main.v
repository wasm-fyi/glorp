module main

__global (
    direct []int
    closure []int
)

@[export: 'benchmark']
fn benchmark() int {
    if direct.len == 0 {
        direct = []int{len: 32 * 32, init: 0}
        closure = []int{len: 32 * 32, init: 0}
    }
    mut digest := 17
    for plan in 0 .. 371 {
        for source in 0 .. 32 {
            for target in 0 .. 32 {
                relationship := target > source &&
                    (source * 13 + target * 19 + plan * 41 + source * target) % 83 < 8 + plan % 23
                direct[source * 32 + target] = if relationship { 1 } else { 0 }
                closure[source * 32 + target] = direct[source * 32 + target]
            }
        }
        for update := 30; update >= 0; update-- {
            for child in update + 1 .. 32 {
                if direct[update * 32 + child] != 0 {
                    for descendant in child + 1 .. 32 {
                        if closure[child * 32 + descendant] != 0 {
                            closure[update * 32 + descendant] = 1
                        }
                    }
                }
            }
        }
        for step in 0 .. 32 {
            for dependency in step + 1 .. 32 {
                if direct[step * 32 + dependency] == 0 {
                    continue
                }
                mut covered := false
                for child in step + 1 .. dependency {
                    if direct[step * 32 + child] != 0 && closure[child * 32 + dependency] != 0 {
                        covered = true
                        break
                    }
                }
                if !covered {
                    digest = (digest * 31 + 11 * step + 17 * dependency) % 16777213
                }
            }
        }
    }
    return digest
}
