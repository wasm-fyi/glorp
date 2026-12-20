package main

MAX_PACKET_BYTES :: 4096
BITMAP_WORDS     :: MAX_PACKET_BYTES / 64
MAX_NAME_LEN     :: 256
MAX_LABEL_LEN    :: 63
MAX_QUESTIONS    :: 16
MAX_RRS          :: 64
MAX_TXT_BYTES    :: 256
MAX_COMP_ENTRIES :: 64

RR_Type :: enum u16 {
	A     = 1,
	NS    = 2,
	CNAME = 5,
	SOA   = 6,
	PTR   = 12,
	MX    = 15,
	TXT   = 16,
	AAAA  = 28,
	SRV   = 33,
	OPT   = 41,
}

RR_Section :: enum u8 {
	Answer     = 0,
	Authority  = 1,
	Additional = 2,
}

Decode_Error :: enum u8 {
	Ok = 0,
	Truncated_Header,
	Truncated_Question,
	Truncated_RR,
	Bad_Label_Type,
	Label_Too_Long,
	Name_Too_Long,
	Pointer_Out_Of_Bounds,
	Pointer_Loop,
	Pointer_Hop_Limit,
	Bad_RData_Length,
	Too_Many_Records,
}

Dns_Header :: struct {
	id:      u16,
	flags:   u16,
	qdcount: u16,
	ancount: u16,
	nscount: u16,
	arcount: u16,
}

Dns_Question :: struct {
	name:     [MAX_NAME_LEN]u8,
	name_len: u16,
	qtype:    u16,
	qclass:   u16,
}

SOA_Data :: struct {
	mname:     [MAX_NAME_LEN]u8,
	mname_len: u16,
	rname:     [MAX_NAME_LEN]u8,
	rname_len: u16,
	serial:    u32,
	refresh:   u32,
	retry:     u32,
	expire:    u32,
	minimum:   u32,
}

SRV_Data :: struct {
	priority:   u16,
	weight:     u16,
	port:       u16,
	target:     [MAX_NAME_LEN]u8,
	target_len: u16,
}

OPT_Data :: struct {
	udp_payload: u16,
	ext_rcode:   u8,
	version:     u8,
	do_bit:      bool,
	option_cnt:  u16,
	option_hash: u64,
}

Dns_RR :: struct {
	section:    RR_Section,
	name:       [MAX_NAME_LEN]u8,
	name_len:   u16,
	rtype:      u16,
	rclass:     u16,
	ttl:        u32,
	rdlength:   u16,
	// Parsed type-specific fields
	ipv4:       [4]u8,
	ipv6:       [16]u8,
	target:     [MAX_NAME_LEN]u8,
	target_len: u16,
	preference: u16,
	txt_len:    u16,
	txt_count:  u16,
	txt_data:   [MAX_TXT_BYTES]u8,
	soa:        SOA_Data,
	srv:        SRV_Data,
	opt:        OPT_Data,
	raw_hash:   u64,
}

Dns_Packet :: struct {
	header:    Dns_Header,
	questions: [MAX_QUESTIONS]Dns_Question,
	q_count:   u16,
	rrs:       [MAX_RRS]Dns_RR,
	rr_count:  u16,
	max_jumps: u16,
}

Visited_Bitmap :: struct {
	words: [BITMAP_WORDS]u64,
}

Comp_Entry :: struct {
	offset:   u16,
	name:     [MAX_NAME_LEN]u8,
	name_len: u16,
}

Dns_Encoder :: struct {
	buf:        [MAX_PACKET_BYTES]u8,
	pos:        u16,
	comp:       [MAX_COMP_ENTRIES]Comp_Entry,
	comp_count: u16,
}
