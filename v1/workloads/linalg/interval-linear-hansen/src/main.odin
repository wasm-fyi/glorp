package main

@(export)
benchmark :: proc "contextless" () -> u64 {
	h: u64 = 14695981039346656037
	if !run_interval_suite(&h) {
		return 0xDEAD5001
	}
	return h
}
