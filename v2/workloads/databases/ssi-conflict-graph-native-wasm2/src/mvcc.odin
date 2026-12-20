package main

MAX_KEYS         :: 256
MAX_VERSIONS     :: 4096
RANGE_BUCKET_SZ  :: 16
NUM_RANGE_BUCKETS :: MAX_KEYS / RANGE_BUCKET_SZ
INVALID_VER      :: u32(0xFFFF_FFFF)
TX_NONE          :: u32(0xFFFF_FFFF)
TS_INF           :: u64(0xFFFF_FFFF_FFFF_FFFF)

TxState :: enum u8 {
	Active = 0,
	Committed = 1,
	Aborted = 2,
}

Version :: struct {
	key:        u16,
	writer_tx:  u32,
	commit_ts:  u64,
	value:      i64,
	prev_ver:   u32,
	present:    bool,
}

MvccStore :: struct {
	heads:     [MAX_KEYS]u32,
	versions:  [MAX_VERSIONS]Version,
	ver_count: u32,
	next_ts:   u64,
}

mvcc_init :: proc "contextless" (s: ^MvccStore) {
	for i in 0 ..< MAX_KEYS {
		s.heads[i] = INVALID_VER
	}
	s.ver_count = 0
	s.next_ts = 10
}

mvcc_seed_key :: proc "contextless" (s: ^MvccStore, key: u16, val: i64) {
	if int(key) >= MAX_KEYS || int(s.ver_count) >= MAX_VERSIONS {
		return
	}
	idx := s.ver_count
	s.ver_count += 1
	s.versions[idx] = Version{
		key       = key,
		writer_tx = TX_NONE,
		commit_ts = 1,
		value     = val,
		prev_ver  = s.heads[key],
		present   = true,
	}
	s.heads[key] = idx
}

// Find latest committed version visible at snapshot `start_ts` (or own uncommitted version).
mvcc_find_visible :: proc "contextless" (
	s: ^MvccStore,
	key: u16,
	tx_id: u32,
	start_ts: u64,
) -> (val: i64, found: bool, ver_idx: u32) {
	cur := s.heads[key]
	for cur != INVALID_VER {
		v := &s.versions[cur]
		if v.writer_tx == tx_id {
			return v.value, v.present, cur
		}
		if v.commit_ts != TS_INF && v.commit_ts <= start_ts {
			return v.value, v.present, cur
		}
		cur = v.prev_ver
	}
	return 0, false, INVALID_VER
}

// Append an uncommitted version at the head of `key`.
mvcc_append_uncommitted :: proc "contextless" (
	s: ^MvccStore,
	key: u16,
	tx_id: u32,
	val: i64,
	present: bool,
) -> u32 {
	if int(s.ver_count) >= MAX_VERSIONS {
		return INVALID_VER
	}
	idx := s.ver_count
	s.ver_count += 1
	s.versions[idx] = Version{
		key       = key,
		writer_tx = tx_id,
		commit_ts = TS_INF,
		value     = val,
		prev_ver  = s.heads[key],
		present   = present,
	}
	s.heads[key] = idx
	return idx
}

// Remove uncommitted versions belonging to an aborted transaction from key chains.
mvcc_rollback_key :: proc "contextless" (s: ^MvccStore, key: u16, tx_id: u32) {
	prev := INVALID_VER
	cur := s.heads[key]
	for cur != INVALID_VER {
		nxt := s.versions[cur].prev_ver
		if s.versions[cur].writer_tx == tx_id && s.versions[cur].commit_ts == TS_INF {
			if prev == INVALID_VER {
				s.heads[key] = nxt
			} else {
				s.versions[prev].prev_ver = nxt
			}
		} else {
			prev = cur
		}
		cur = nxt
	}
}
