package main

NUM_ROWS :: 2048

Row :: struct {
	partition_key: i32,
	row_id:        u32,
	order_key:     i64,
	value:         i64,
}

WindowResult :: struct {
	row_number:  u32,
	rank:        u32,
	dense_rank:  u32,
	lag2:        i64,
	lead2:       i64,
	first_val:   i64,
	last_val:    i64,
	running_sum: i64,
	rows_sum:    i64,
	rows_count:  u32,
	rows_min:    i64,
	rows_max:    i64,
	range_sum:   i64,
	range_count: u32,
	range_min:   i64,
	range_max:   i64,
}

MonoDeque :: struct {
	indices: [NUM_ROWS]int,
	head:    int,
	tail:    int,
}

deque_reset :: proc "contextless" (d: ^MonoDeque) {
	d.head = 0
	d.tail = 0
}

deque_empty :: proc "contextless" (d: ^MonoDeque) -> bool {
	return d.head == d.tail
}

deque_front :: proc "contextless" (d: ^MonoDeque) -> int {
	return d.indices[d.head]
}

deque_back :: proc "contextless" (d: ^MonoDeque) -> int {
	return d.indices[d.tail - 1]
}

deque_pop_front :: proc "contextless" (d: ^MonoDeque) {
	d.head += 1
}

deque_pop_back :: proc "contextless" (d: ^MonoDeque) {
	d.tail -= 1
}

deque_push_back :: proc "contextless" (d: ^MonoDeque, idx: int) {
	d.indices[d.tail] = idx
	d.tail += 1
}
