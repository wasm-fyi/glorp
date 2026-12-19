package main

MAX_RANGES :: 16
MAX_PARAMS :: 4

Slice :: struct {
	off: u16,
	len: u16,
}

Param :: struct {
	key: Slice,
	val: Slice,
}

Media_Range :: struct {
	type_s:      Slice,
	subtype_s:   Slice,
	params:      [MAX_PARAMS]Param,
	param_count: u8,
	q_milli:     u16, // 0..1000
	order:       u16,
}

Weighted_Token :: struct {
	token:   Slice,
	q_milli: u16,
	order:   u16,
}

Media_List :: struct {
	src:   string,
	items: [MAX_RANGES]Media_Range,
	count: u8,
}

Token_List :: struct {
	src:   string,
	items: [MAX_RANGES]Weighted_Token,
	count: u8,
}

Candidate_Media :: struct {
	mime: string,
	q_server: u16, // 0..1000 server preference tie-breaker
}

Candidate_Encoding :: struct {
	coding:   string,
	q_server: u16,
}

Candidate_Lang :: struct {
	tag:      string,
	q_server: u16,
}

Negotiation_Result :: struct {
	status_code:  u16, // 200 or 406
	media_idx:    i16,
	encoding_idx: i16,
	lang_idx:     i16,
	media_q:      u16,
	enc_q:        u16,
	lang_q:       u16,
	vary_mask:    u8, // bit 0: Accept, bit 1: Accept-Encoding, bit 2: Accept-Language
}
