package main

@(export)
benchmark :: proc "c" () -> u64 {
	h := FNV1A_OFFSET

	ok: bool
	h, ok = run_cdcl_sat_suite(h)
	if !ok do return h

	h, ok = run_simplex_lp_suite(h)
	if !ok do return h

	h, ok = run_mip_bnb_suite(h)
	if !ok do return h

	h, ok = run_hungarian_suite(h)
	if !ok do return h

	h, ok = run_dlx_suite(h)
	if !ok do return h

	return h
}
