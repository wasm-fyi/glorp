package main

FB_W :: 256
FB_H :: 192
TILE_SIZE :: 16
TILES_X :: FB_W / TILE_SIZE
TILES_Y :: FB_H / TILE_SIZE
TILE_PIXELS :: TILE_SIZE * TILE_SIZE
TOTAL_TILES :: TILES_X * TILES_Y

Tile :: struct {
	rgba:  [TILE_PIXELS]u32,
	inv_z: [TILE_PIXELS]f32,
}

TiledFramebuffer :: struct {
	tiles:        [TOTAL_TILES]Tile,
	pixels_drawn: u64,
}

g_fb: TiledFramebuffer

fb_clear :: proc "contextless" (fb: ^TiledFramebuffer, clear_col: u32) {
	for t in 0 ..< TOTAL_TILES {
		for p in 0 ..< TILE_PIXELS {
			fb.tiles[t].rgba[p] = clear_col
			fb.tiles[t].inv_z[p] = 0.0
		}
	}
	fb.pixels_drawn = 0
}
