package main

MAX_PATCH_FIELDS :: 32
MAX_PATCH_ELEMS  :: 32

// Structural Copy-on-Write JSONB field/element patcher.
// Reconstructs only ancestor nodes on the path into `dst` while copying
// unchanged sibling subtrees byte-for-byte (since all JSONB subtrees are relative-addressed).
cow_patch_rec :: proc "contextless" (
	src: []u8,
	node_off: u32,
	segs: []PathSeg,
	depth: int,
	num_segs: int,
	new_buf: []u8,
	new_val_off: u32,
	new_val_len: u32,
	dst: []u8,
	dst_pos: ^u32,
) -> (u32, bool) {
	if depth == num_segs {
		out_off := dst_pos^
		for b in u32(0) ..< new_val_len {
			dst[out_off + b] = new_buf[new_val_off + b]
		}
		dst_pos^ = out_off + new_val_len
		return out_off, true
	}

	seg := segs[depth]
	if seg.kind == .Field {
		if src[node_off] != TAG_OBJ {
			return 0, false
		}
		cnt := get_u32(src, node_off + 1)
		if cnt >= MAX_PATCH_FIELDS {
			return 0, false
		}

		// Reserve temporary child space at end of dst? No, write patched child into a scratch slice or directly:
		// First check if target key already exists via O(log K) lookup
		target_val_off, exists := obj_lookup(src, node_off, seg.key)

		// If nested path doesn't exist yet and depth + 1 < num_segs, fail cleanly
		if !exists && depth + 1 < num_segs {
			return 0, false
		}

		// Recursively materialize patched child FIRST into dst_pos^
		patched_child_off: u32 = 0
		patched_child_len: u32 = 0
		child_in_dst := false
		if exists {
			sub_off, ok := cow_patch_rec(
				src, target_val_off, segs, depth + 1, num_segs,
				new_buf, new_val_off, new_val_len, dst, dst_pos,
			)
			if !ok {
				return 0, false
			}
			patched_child_off = sub_off
			patched_child_len = dst_pos^ - sub_off
			child_in_dst = true
		} else {
			// Inserting new leaf key at depth == num_segs - 1
			patched_child_off = new_val_off
			patched_child_len = new_val_len
			child_in_dst = false
		}

		// Build field descriptor list (keeping sorted order; untouched siblings point directly into `src`)
		fields: [MAX_PATCH_FIELDS]ObjFieldInput
		// Temporary copy of patched child into scratch buffer if it's in `dst` so `build_object_node` can assemble cleanly
		scratch: [4096]u8
		if child_in_dst {
			if patched_child_len > 4096 {
				return 0, false
			}
			for b in u32(0) ..< patched_child_len {
				scratch[b] = dst[patched_child_off + b]
			}
			// Rewind dst_pos to overwrite temporary child with final assembled object
			dst_pos^ = patched_child_off
		}

		// Assemble unified source slice? Untouched siblings live in `src`, patched child lives in `scratch` or `new_buf`.
		// We write the patched child into `dst` temporarily after reserving space? Even simpler:
		// Copy all untouched siblings + patched child into a single contiguous staging buffer in dst? No, write object header + keys + copy each value from either `src` or `scratch`/`new_buf`!
		n_fields := int(cnt)
		replaced := false
		for i in u32(0) ..< cnt {
			e_off := node_off + OBJ_HDR_SIZE + i * OBJ_ENTRY_SIZE
			k_rel := get_u32(src, e_off + 0)
			k_len := get_u32(src, e_off + 4)
			v_rel := get_u32(src, e_off + 8)
			k_slice := src[node_off + k_rel : node_off + k_rel + k_len]
			if cmp_bytes(k_slice, seg.key) == 0 {
				fields[i] = ObjFieldInput{
					key     = seg.key,
					val_off = 0, // marker: comes from patched buffer
					val_len = patched_child_len,
				}
				replaced = true
			} else {
				v_off := node_off + v_rel
				fields[i] = ObjFieldInput{
					key     = k_slice,
					val_off = v_off | 0x80000000, // high bit = comes from `src`
					val_len = node_byte_size(src, v_off),
				}
			}
		}
		if !replaced {
			fields[n_fields] = ObjFieldInput{
				key     = seg.key,
				val_off = 0,
				val_len = patched_child_len,
			}
			n_fields += 1
		}

		// Sort fields by key
		for i in 1 ..< n_fields {
			cur := fields[i]
			j := i - 1
			for j >= 0 && cmp_bytes(fields[j].key, cur.key) > 0 {
				fields[j + 1] = fields[j]
				j -= 1
			}
			fields[j + 1] = cur
		}

		obj_off := dst_pos^
		dst[obj_off] = TAG_OBJ
		put_u32(dst, obj_off + 1, u32(n_fields))
		cursor := obj_off + OBJ_HDR_SIZE + u32(n_fields) * OBJ_ENTRY_SIZE

		for i in 0 ..< n_fields {
			kb := fields[i].key
			kl := u32(len(kb))
			e_off := obj_off + OBJ_HDR_SIZE + u32(i) * OBJ_ENTRY_SIZE
			put_u32(dst, e_off + 0, cursor - obj_off)
			put_u32(dst, e_off + 4, kl)
			for b in u32(0) ..< kl {
				dst[cursor + b] = kb[b]
			}
			cursor += kl
		}

		for i in 0 ..< n_fields {
			e_off := obj_off + OBJ_HDR_SIZE + u32(i) * OBJ_ENTRY_SIZE
			put_u32(dst, e_off + 8, cursor - obj_off)
			vlen := fields[i].val_len
			raw_off := fields[i].val_off
			if (raw_off & 0x80000000) != 0 {
				soff := raw_off & 0x7FFFFFFF
				for b in u32(0) ..< vlen {
					dst[cursor + b] = src[soff + b]
				}
			} else if child_in_dst {
				for b in u32(0) ..< vlen {
					dst[cursor + b] = scratch[b]
				}
			} else {
				for b in u32(0) ..< vlen {
					dst[cursor + b] = new_buf[new_val_off + b]
				}
			}
			cursor += vlen
		}

		put_u32(dst, obj_off + 5, cursor - obj_off)
		dst_pos^ = cursor
		return obj_off, true
	}

	if seg.kind == .Index {
		if src[node_off] != TAG_ARR {
			return 0, false
		}
		cnt := get_u32(src, node_off + 1)
		if seg.idx >= cnt || cnt >= MAX_PATCH_ELEMS {
			return 0, false
		}
		target_off, ok := arr_get(src, node_off, seg.idx)
		if !ok {
			return 0, false
		}

		sub_off, pok := cow_patch_rec(
			src, target_off, segs, depth + 1, num_segs,
			new_buf, new_val_off, new_val_len, dst, dst_pos,
		)
		if !pok {
			return 0, false
		}
		sub_len := dst_pos^ - sub_off
		if sub_len > 4096 {
			return 0, false
		}
		scratch: [4096]u8
		for b in u32(0) ..< sub_len {
			scratch[b] = dst[sub_off + b]
		}
		dst_pos^ = sub_off

		arr_off := dst_pos^
		dst[arr_off] = TAG_ARR
		put_u32(dst, arr_off + 1, cnt)
		cursor := arr_off + ARR_HDR_SIZE + cnt * 4
		for i in u32(0) ..< cnt {
			put_u32(dst, arr_off + ARR_HDR_SIZE + i * 4, cursor - arr_off)
			if i == seg.idx {
				for b in u32(0) ..< sub_len {
					dst[cursor + b] = scratch[b]
				}
				cursor += sub_len
			} else {
				eoff := arr_off + ARR_HDR_SIZE + i * 4
				_ = eoff
				orig_off, _ := arr_get(src, node_off, i)
				olen := node_byte_size(src, orig_off)
				for b in u32(0) ..< olen {
					dst[cursor + b] = src[orig_off + b]
				}
				cursor += olen
			}
		}
		put_u32(dst, arr_off + 5, cursor - arr_off)
		dst_pos^ = cursor
		return arr_off, true
	}

	return 0, false
}

jsonb_cow_patch :: proc "contextless" (
	src: []u8,
	root_off: u32,
	path: []u8,
	new_buf: []u8,
	new_val_off: u32,
	new_val_len: u32,
	dst: []u8,
	dst_pos: ^u32,
) -> (u32, bool) {
	segs: [MAX_PATH_SEGS]PathSeg
	nseg := parse_jsonpath(path, segs[:])
	return cow_patch_rec(src, root_off, segs[:], 0, nseg, new_buf, new_val_off, new_val_len, dst, dst_pos)
}
