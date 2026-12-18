package main

MAX_PATH_SEGS :: 8
MAX_MATCHES   :: 64

PathSegKind :: enum u8 {
	Field    = 0,
	Index    = 1,
	Wildcard = 2,
}

PathSeg :: struct {
	kind: PathSegKind,
	key:  []u8,
	idx:  u32,
}

parse_jsonpath :: proc "contextless" (path: []u8, segs: []PathSeg) -> int {
	n := len(path)
	i := 0
	if i < n && path[i] == '$' {
		i += 1
	}
	cnt := 0
	for i < n && cnt < len(segs) {
		if path[i] == '.' {
			i += 1
			start := i
			for i < n && path[i] != '.' && path[i] != '[' {
				i += 1
			}
			if i > start {
				segs[cnt] = PathSeg{kind = .Field, key = path[start:i]}
				cnt += 1
			}
		} else if path[i] == '[' {
			i += 1
			if i < n && path[i] == '*' {
				i += 1
				if i < n && path[i] == ']' {
					i += 1
				}
				segs[cnt] = PathSeg{kind = .Wildcard}
				cnt += 1
			} else {
				idx: u32 = 0
				for i < n && path[i] >= '0' && path[i] <= '9' {
					idx = idx * 10 + u32(path[i] - '0')
					i += 1
				}
				if i < n && path[i] == ']' {
					i += 1
				}
				segs[cnt] = PathSeg{kind = .Index, idx = idx}
				cnt += 1
			}
		} else {
			break
		}
	}
	return cnt
}

eval_path_rec :: proc "contextless" (
	buf: []u8,
	node_off: u32,
	segs: []PathSeg,
	depth: int,
	num_segs: int,
	out_offs: []u32,
	out_cnt: ^int,
) {
	if depth == num_segs {
		if out_cnt^ < len(out_offs) {
			out_offs[out_cnt^] = node_off
			out_cnt^ += 1
		}
		return
	}

	seg := segs[depth]
	switch seg.kind {
	case .Field:
		child_off, ok := obj_lookup(buf, node_off, seg.key)
		if ok {
			eval_path_rec(buf, child_off, segs, depth + 1, num_segs, out_offs, out_cnt)
		}
	case .Index:
		child_off, ok := arr_get(buf, node_off, seg.idx)
		if ok {
			eval_path_rec(buf, child_off, segs, depth + 1, num_segs, out_offs, out_cnt)
		}
	case .Wildcard:
		if buf[node_off] == TAG_ARR {
			cnt := get_u32(buf, node_off + 1)
			for idx in u32(0) ..< cnt {
				child_off, ok := arr_get(buf, node_off, idx)
				if ok {
					eval_path_rec(buf, child_off, segs, depth + 1, num_segs, out_offs, out_cnt)
				}
			}
		}
	}
}

jsonpath_query :: proc "contextless" (
	buf: []u8,
	root_off: u32,
	path: []u8,
	out_offs: []u32,
) -> int {
	segs: [MAX_PATH_SEGS]PathSeg
	nseg := parse_jsonpath(path, segs[:])
	cnt := 0
	eval_path_rec(buf, root_off, segs[:], 0, nseg, out_offs, &cnt)
	return cnt
}

hash_node_value :: proc "contextless" (h0: u64, buf: []u8, off: u32) -> u64 {
	h := h0
	sz := node_byte_size(buf, off)
	for i in u32(0) ..< sz {
		h = (h ~ u64(buf[off + i])) * 1099511628211
	}
	return h
}
