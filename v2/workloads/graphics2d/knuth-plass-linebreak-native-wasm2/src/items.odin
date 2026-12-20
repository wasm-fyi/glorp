package main

MAX_ITEMS :: 1024
MAX_BREAKS :: 256
MAX_LINES :: 128

INF_PENALTY :: 10000.0
INF_STRETCH :: 1.0e9
DEMERIT_INF :: 1.0e18
FLAG_DEMERIT :: 3000.0
FITNESS_DEMERIT :: 3000.0

ItemKind :: enum u8 {
	Box     = 0,
	Glue    = 1,
	Penalty = 2,
}

Item :: struct {
	kind:    ItemKind,
	width:   f64,
	stretch: f64,
	shrink:  f64,
	penalty: f64,
	flagged: bool,
}

ItemStream :: struct {
	items: [MAX_ITEMS]Item,
	count: u32,
	// Prefix sums after consuming item i (index i+1 holds sum of items[0..=i])
	pref_w:       [MAX_ITEMS + 1]f64,
	pref_stretch: [MAX_ITEMS + 1]f64,
	pref_shrink:  [MAX_ITEMS + 1]f64,
}

stream_reset :: proc "contextless" (s: ^ItemStream) {
	s.count = 0
}

stream_push_box :: proc "contextless" (s: ^ItemStream, w: f64) {
	if s.count >= MAX_ITEMS do return
	s.items[s.count] = Item{kind = .Box, width = w}
	s.count += 1
}

stream_push_glue :: proc "contextless" (s: ^ItemStream, w, stretch, shrink: f64) {
	if s.count >= MAX_ITEMS do return
	s.items[s.count] = Item{kind = .Glue, width = w, stretch = stretch, shrink = shrink}
	s.count += 1
}

stream_push_penalty :: proc "contextless" (s: ^ItemStream, w, p: f64, flagged: bool) {
	if s.count >= MAX_ITEMS do return
	s.items[s.count] = Item{kind = .Penalty, width = w, penalty = p, flagged = flagged}
	s.count += 1
}

stream_finish_paragraph :: proc "contextless" (s: ^ItemStream) {
	// TeX finishing glue + forced break penalty
	stream_push_penalty(s, 0.0, INF_PENALTY, false)
	stream_push_glue(s, 0.0, INF_STRETCH, 0.0)
	stream_push_penalty(s, 0.0, -INF_PENALTY, true)

	s.pref_w[0] = 0.0
	s.pref_stretch[0] = 0.0
	s.pref_shrink[0] = 0.0
	for i: u32 = 0; i < s.count; i += 1 {
		it := s.items[i]
		dw := it.kind == .Penalty ? 0.0 : it.width
		ds := it.kind == .Glue ? it.stretch : 0.0
		dk := it.kind == .Glue ? it.shrink : 0.0
		s.pref_w[i + 1] = s.pref_w[i] + dw
		s.pref_stretch[i + 1] = s.pref_stretch[i] + ds
		s.pref_shrink[i + 1] = s.pref_shrink[i] + dk
	}
}
