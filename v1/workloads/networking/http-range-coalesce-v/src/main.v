module main

__global (
    begin_at []int
    end_at []int
)

@[export: 'benchmark']
fn benchmark() int {
    if begin_at.len == 0 {
        begin_at = []int{len: 37, init: 0}
        end_at = []int{len: 37, init: 0}
    }
    mut digest := 17
    for request in 0 .. 551 {
        size := 1700 + (request * 31 + request / 17 * 41) % 9711
        mut valid := 0
        for range_index in 0 .. 37 {
            span := 17 + (range_index * 43 + request * 7) % 510
            mut start := (range_index * 187 + request * 301) % (size + 870)
            mut finish := start + span
            if (range_index + request) % 13 == 1 {
                start = size - span
                finish = size
            } else if (range_index - request) % 11 == 0 {
                finish = size
            }
            if start >= size {
                continue
            }
            if start < 0 {
                start = 0
            }
            if finish > size {
                finish = size
            }
            mut slot := valid
            for slot > 0 && begin_at[slot - 1] > start {
                begin_at[slot] = begin_at[slot - 1]
                end_at[slot] = end_at[slot - 1]
                slot--
            }
            begin_at[slot] = start
            end_at[slot] = finish
            valid++
        }
        mut index := 0
        for index < valid {
            from := begin_at[index]
            mut to := end_at[index]
            index++
            for index < valid && begin_at[index] <= to {
                if end_at[index] > to {
                    to = end_at[index]
                }
                index++
            }
            digest = (digest * 31 + 3 * from + 7 * (to - from)) % 16777213
        }
        digest = (digest * 31 + size + valid) % 16777213
    }
    return digest
}
