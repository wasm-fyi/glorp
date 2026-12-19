package main

MAX_WMES :: 512
WME_WORDS :: MAX_WMES / 32 // 16 words of 32 bits
MAX_ALPHA_NODES :: 32
MAX_BETA_NODES :: 24
MAX_TOKENS :: 2048
BETA_HASH_CAP :: 4096 // power of 2
MAX_RULES :: 24
MAX_ACTIONS :: 96
MAX_AGENDA :: 2048

AlphaTestOp :: enum u8 {
	EQ = 0,
	NEQ = 1,
	GT = 2,
	LT = 3,
	GE = 4,
	RANGE = 5,
	MASK_ANY = 6,
	MASK_ALL = 7,
}

AlphaNode :: struct {
	attr_expected: i32,
	op:            AlphaTestOp,
	arg1:          i32,
	arg2:          i32,
	tag_mask:      u32,
	bitmask:       [WME_WORDS]u32,
	match_count:   u32,
}

JoinField :: enum u8 {
	ENTITY = 0,
	VAL    = 1,
	TAGS   = 2,
}

BetaNode :: struct {
	id:              u16,
	is_root_left:    bool, // true => left input is alpha[left_id], false => beta[left_id]
	left_id:         u16,
	right_alpha_id:  u16,
	left_field:      JoinField,
	right_field:     JoinField,
	terminal_rule:   i16, // >= 0 if terminal node feeding rule
	child_beta_0:    i16, // -1 if none
	child_beta_1:    i16, // -1 if none
}

BetaToken :: struct {
	token_id:    u32,
	beta_id:     u16,
	wme_idx:     u16,
	parent_idx:  i32,
	join_key:    i32,
	entity:      i32,
	val:         i32,
	tags:        u32,
	recency_sum: u32,
	generation:  u32,
	alive:       u8,
}

ActionOp :: enum u8 {
	ASSERT_DERIVED = 0,
	RETRACT_RIGHT  = 1,
	RETRACT_PARENT = 2,
	MODIFY_ADD     = 3,
	ACCUM_SCORE    = 4,
}

RuleAction :: struct {
	op:       ActionOp,
	attr:     i32,
	val:      i32,
	tag_bits: u32,
}

RuleDef :: struct {
	id:          u16,
	salience:    i32,
	specificity: u32,
	action_start: u16,
	action_len:   u16,
	fire_limit:   u32,
}

Activation :: struct {
	priority:   u64,
	rule_id:    u16,
	token_idx:  u32,
	generation: u32,
}

BetaHashSlot :: struct {
	key_hash:  u64,
	beta_id:   u16,
	is_left:   u8,
	state:     u8, // 0 = empty, 1 = occupied, 2 = tombstone
	join_key:  i32,
	token_idx: u32,
}

ReteVM :: struct {
	// SoA Working Memory for SIMD128 alpha filtering
	wme_id:      [MAX_WMES]u32,
	wme_entity:  [MAX_WMES]i32,
	wme_attr:    [MAX_WMES]i32,
	wme_val:     [MAX_WMES]i32,
	wme_tags:    [MAX_WMES]u32,
	wme_recency: [MAX_WMES]u32,
	wme_alive:   [MAX_WMES]u8,
	wme_count:   u32,
	next_wme_id: u32,
	clock:       u32,

	// Alpha network
	alphas:      [MAX_ALPHA_NODES]AlphaNode,
	num_alphas:  u32,

	// Beta network & tokens
	betas:       [MAX_BETA_NODES]BetaNode,
	num_betas:   u32,
	tokens:      [MAX_TOKENS]BetaToken,
	num_tokens:  u32,
	hash_table:  [BETA_HASH_CAP]BetaHashSlot,

	// Rules & actions
	rules:       [MAX_RULES]RuleDef,
	num_rules:   u32,
	actions:     [MAX_ACTIONS]RuleAction,
	num_actions: u32,

	// Conflict-set agenda max-heap
	agenda:      [MAX_AGENDA]Activation,
	agenda_len:  u32,

	// Telemetry & domain state
	rule_fires:     [MAX_RULES]u32,
	total_asserts:  u64,
	total_retracts: u64,
	total_fires:    u64,
	alpha_checks:   u64,
	beta_matches:   u64,
	domain_score:   i64,
}

g_vm: ReteVM
