package main

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32

MAX_TRACKS :: 64
MAX_ITEMS  :: 96
MAX_OCC_ROWS :: 64

TrackKind :: enum u8 {
	FixedPx,
	Percent,
	MinContent,
	MaxContent,
	Auto,
	FlexFr,
	MinMax,
	FitContent,
}

TrackSpec :: struct {
	kind:      TrackKind,
	min_kind:  TrackKind,
	max_kind:  TrackKind,
	min_val:   f32,
	max_val:   f32,
}

GridTrack :: struct {
	spec:         TrackSpec,
	base_size:    f32,
	growth_limit: f32,
	inf_limit:    bool,
	frozen:       bool,
	in_work:      bool,
	item_incur:   f32,
	offset:       f32,
}

AlignMode :: enum u8 {
	Stretch,
	Start,
	Center,
	End,
}

GridItem :: struct {
	// Input placement (0-based explicit index, or -1 for auto)
	def_col:       i32,
	def_row:       i32,
	col_span:      i32,
	row_span:      i32,
	// Intrinsic content sizes
	min_w:         f32,
	max_w:         f32,
	min_h:         f32,
	max_h:         f32,
	// Wrapped text area (if > 0, min_h/max_h adapt to resolved col width)
	text_area:     f32,
	justify_self:  AlignMode,
	align_self:    AlignMode,
	// Resolved grid cells (0-based)
	col:           i32,
	row:           i32,
	// Resolved geometry [x, y, w, h]
	rect:          F32x4,
}

GridEngine :: struct {
	explicit_cols: i32,
	explicit_rows: i32,
	num_cols:      i32,
	num_rows:      i32,
	num_items:     i32,
	dense:         bool,
	col_flow:      bool,
	definite_w:    bool,
	definite_h:    bool,
	container_w:   f32,
	container_h:   f32,
	col_gap:       f32,
	row_gap:       f32,
	auto_col_spec: TrackSpec,
	auto_row_spec: TrackSpec,
	cols:          [MAX_TRACKS]GridTrack,
	rows:          [MAX_TRACKS]GridTrack,
	items:         [MAX_ITEMS]GridItem,
	// 64 rows x 64 cols occupancy bitmask
	occ:           [MAX_OCC_ROWS]u64,
}

make_fixed_spec :: proc "contextless" (px: f32) -> TrackSpec {
	return TrackSpec{kind = .FixedPx, min_kind = .FixedPx, max_kind = .FixedPx, min_val = px, max_val = px}
}

make_pct_spec :: proc "contextless" (pct: f32) -> TrackSpec {
	return TrackSpec{kind = .Percent, min_kind = .Percent, max_kind = .Percent, min_val = pct, max_val = pct}
}

make_fr_spec :: proc "contextless" (fr: f32) -> TrackSpec {
	return TrackSpec{kind = .FlexFr, min_kind = .Auto, max_kind = .FlexFr, min_val = 0.0, max_val = fr}
}

make_auto_spec :: proc "contextless" () -> TrackSpec {
	return TrackSpec{kind = .Auto, min_kind = .Auto, max_kind = .Auto, min_val = 0.0, max_val = 0.0}
}

make_minmax_spec :: proc "contextless" (min_k: TrackKind, min_v: f32, max_k: TrackKind, max_v: f32) -> TrackSpec {
	return TrackSpec{kind = .MinMax, min_kind = min_k, max_kind = max_k, min_val = min_v, max_val = max_v}
}

make_fit_content_spec :: proc "contextless" (limit: f32) -> TrackSpec {
	return TrackSpec{kind = .FitContent, min_kind = .MinContent, max_kind = .FitContent, min_val = 0.0, max_val = limit}
}
