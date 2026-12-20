module main

__global (
    local_minute []int
)

fn utc_offset(utc int, spring int, autumn int) int {
    return if utc >= spring && utc < autumn { -240 } else { -300 }
}

fn resolve(wall int, spring int, autumn int, take_later bool) int {
    standard := wall + 300
    daylight := wall + 240
    standard_ok := standard + utc_offset(standard, spring, autumn) == wall
    daylight_ok := daylight + utc_offset(daylight, spring, autumn) == wall
    if standard_ok && (!daylight_ok || take_later) {
        return standard
    }
    if daylight_ok {
        return daylight
    }
    return -1
}

@[export: 'benchmark']
fn benchmark() int {
    if local_minute.len == 0 {
        local_minute = []int{len: 419, init: 0}
    }
    mut digest := 17
    for airport in 0 .. 31 {
        spring := (65 + airport % 8) * 1440 + 420
        autumn := (302 + airport % 6) * 1440 + 360
        for season in 0 .. 2 {
            transition := if season == 0 { spring - 300 } else { autumn - 300 }
            for slot in 0 .. local_minute.len {
                delta := (slot * 119 + slot / 37 * 31 + airport * 9) % 3201 - 1600
                local_minute[slot] = transition + delta
            }
            for row in 0 .. local_minute.len {
                time := resolve(local_minute[row], spring, autumn, row % 3 == 0)
                contribution := if time < 0 { 19 } else { time % 1440 + 73 }
                digest = (digest * 31 + contribution * 3 + row % 17) % 16777213
            }
        }
    }
    return digest
}
