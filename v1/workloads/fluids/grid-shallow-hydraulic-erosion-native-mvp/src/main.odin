package main

g_grid: ErosionGrid

@(export)
benchmark :: proc "c" () -> u64 {
	digest, ok := run_erosion_simulation(&g_grid)
	if !ok {
		return digest
	}
	return digest
}
