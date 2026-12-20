package main

// Compressed MLA KV Cache: stores ONLY low-rank latent c_KV (32 dims)
// and single shared decoupled RoPE key k_rope (16 dims) per token per layer.
MlaKvCache :: struct {
	c_kv:   [N_LAYERS][MAX_SEQ][D_KV_LATENT]f32,
	k_rope: [N_LAYERS][MAX_SEQ][D_ROPE]f32,
	len:    int,
}

kv_cache_reset :: proc "contextless" (cache: ^MlaKvCache) {
	cache.len = 0
}
