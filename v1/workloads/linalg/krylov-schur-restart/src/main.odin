package main

@(export)
benchmark :: proc "contextless" () -> u64 {
	h: u64 = 14695981039346656037
	err := run_krylov_schur_suite_code(&h)
	if err != 0 {
		return err
	}
	return h
}
