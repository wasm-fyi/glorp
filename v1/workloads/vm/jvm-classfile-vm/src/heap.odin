package main

// Precise Mark-and-Sweep Garbage Collector and JVM Heap.

NULL_REF       :: i32(0)
MAX_HEAP_OBJS  :: 4096
MAX_OBJ_FIELDS :: 8
MAX_ARRAY_CAP  :: 128

Slot :: struct {
	is_ref: bool,
	raw:    i32,
}

slot_int :: proc "contextless" (v: i32) -> Slot {
	return Slot{is_ref = false, raw = v}
}

slot_ref :: proc "contextless" (r: i32) -> Slot {
	return Slot{is_ref = true, raw = r}
}

Obj_Kind :: enum u8 {
	Free      = 0,
	Instance  = 1,
	Int_Array = 2,
	Ref_Array = 3,
}

Heap_Object :: struct {
	kind:     Obj_Kind,
	marked:   bool,
	class_id: i32,
	length:   i32, // field count for Instance, array length for Arrays
	next_free: i32,
	fields:   [MAX_OBJ_FIELDS]Slot,
	arr_off:  i32, // offset into int_arr_pool or ref_arr_pool
}

MAX_ARR_CHUNKS :: 512

Heap :: struct {
	objs:           [MAX_HEAP_OBJS]Heap_Object, // index 0 reserved for NULL_REF
	free_head:      i32,
	live_count:     i32,
	alloc_since_gc: i32,
	gc_threshold:   i32,
	gc_cycles:      u32,
	total_allocs:   u32,
	total_freed:    u32,

	// Fixed-block array backing storage (each chunk holds MAX_ARRAY_CAP elements)
	int_chunks:     [MAX_ARR_CHUNKS][MAX_ARRAY_CAP]i32,
	ref_chunks:     [MAX_ARR_CHUNKS][MAX_ARRAY_CAP]i32,
	chunk_used:     [MAX_ARR_CHUNKS]bool,

	// Explicit mark stack for non-recursive DFS tracing
	mark_stack:     [MAX_HEAP_OBJS]i32,
}

heap_init :: proc "contextless" (h: ^Heap) {
	h.live_count = 0
	h.alloc_since_gc = 0
	h.gc_threshold = 768
	h.gc_cycles = 0
	h.total_allocs = 0
	h.total_freed = 0

	h.objs[0] = Heap_Object{kind = .Free}
	for i in 1..<MAX_HEAP_OBJS {
		h.objs[i].kind = .Free
		h.objs[i].marked = false
		h.objs[i].arr_off = -1
		h.objs[i].next_free = (i + 1 < MAX_HEAP_OBJS) ? i32(i + 1) : 0
	}
	h.free_head = 1

	for c in 0..<MAX_ARR_CHUNKS {
		h.chunk_used[c] = false
	}
}

heap_alloc_chunk :: proc "contextless" (h: ^Heap) -> i32 {
	for c in 0..<MAX_ARR_CHUNKS {
		if !h.chunk_used[c] {
			h.chunk_used[c] = true
			return i32(c)
		}
	}
	return -1
}

heap_mark_ref :: proc "contextless" (h: ^Heap, ref: i32, top: ^i32) {
	if ref <= 0 || int(ref) >= MAX_HEAP_OBJS do return
	obj := &h.objs[ref]
	if obj.kind == .Free || obj.marked do return
	obj.marked = true
	if int(top^) < MAX_HEAP_OBJS {
		h.mark_stack[top^] = ref
		top^ += 1
	}
}

heap_gc :: proc "contextless" (vm: ^JVM) {
	h := &vm.heap
	top: i32 = 0

	// 1. Mark roots from all active JVM call frames (locals + operand stack)
	for fidx in 0..<int(vm.frame_count) {
		f := &vm.frames[fidx]
		for i in 0..<int(f.max_locals) {
			if f.locals[i].is_ref {
				heap_mark_ref(h, f.locals[i].raw, &top)
			}
		}
		for i in 0..<int(f.sp) {
			if f.stack[i].is_ref {
				heap_mark_ref(h, f.stack[i].raw, &top)
			}
		}
	}

	// 2. Mark roots from class static fields
	for c in 0..<int(vm.class_count) {
		cls := &vm.classes[c]
		for s in 0..<int(cls.static_count) {
			if cls.statics[s].is_ref {
				heap_mark_ref(h, cls.statics[s].raw, &top)
			}
		}
	}

	// 3. Mark pending exception root
	if vm.pending_exc != NULL_REF {
		heap_mark_ref(h, vm.pending_exc, &top)
	}

	// 4. Trace object graph iteratively
	for top > 0 {
		top -= 1
		ref := h.mark_stack[top]
		obj := &h.objs[ref]
		#partial switch obj.kind {
		case .Instance:
			n := int(obj.length)
			if n > MAX_OBJ_FIELDS do n = MAX_OBJ_FIELDS
			for i in 0..<n {
				if obj.fields[i].is_ref {
					heap_mark_ref(h, obj.fields[i].raw, &top)
				}
			}
		case .Ref_Array:
			if obj.arr_off >= 0 {
				c := obj.arr_off
				for i in 0..<int(obj.length) {
					heap_mark_ref(h, h.ref_chunks[c][i], &top)
				}
			}
		}
	}

	// 5. Sweep unreachable objects back to free list
	for i in 1..<MAX_HEAP_OBJS {
		obj := &h.objs[i]
		if obj.kind == .Free do continue
		if obj.marked {
			obj.marked = false
		} else {
			if (obj.kind == .Int_Array || obj.kind == .Ref_Array) && obj.arr_off >= 0 {
				h.chunk_used[obj.arr_off] = false
				obj.arr_off = -1
			}
			obj.kind = .Free
			obj.next_free = h.free_head
			h.free_head = i32(i)
			h.live_count -= 1
			h.total_freed += 1
		}
	}

	h.alloc_since_gc = 0
	h.gc_cycles += 1
}

heap_alloc_slot :: proc "contextless" (vm: ^JVM) -> i32 {
	h := &vm.heap
	if h.free_head == 0 || h.alloc_since_gc >= h.gc_threshold {
		heap_gc(vm)
	}
	if h.free_head == 0 do return NULL_REF
	ref := h.free_head
	h.free_head = h.objs[ref].next_free
	h.live_count += 1
	h.alloc_since_gc += 1
	h.total_allocs += 1
	return ref
}

heap_new_instance :: proc "contextless" (vm: ^JVM, class_id: i32) -> i32 {
	ref := heap_alloc_slot(vm)
	if ref == NULL_REF do return NULL_REF
	cls := &vm.classes[class_id]
	obj := &vm.heap.objs[ref]
	obj.kind = .Instance
	obj.marked = false
	obj.class_id = class_id
	obj.length = cls.inst_field_cnt
	obj.arr_off = -1
	for i in 0..<MAX_OBJ_FIELDS {
		obj.fields[i] = Slot{is_ref = false, raw = 0}
	}
	return ref
}

heap_new_int_array :: proc "contextless" (vm: ^JVM, length: i32) -> i32 {
	if length < 0 || length > MAX_ARRAY_CAP do return NULL_REF
	ref := heap_alloc_slot(vm)
	if ref == NULL_REF do return NULL_REF
	chunk := heap_alloc_chunk(&vm.heap)
	if chunk < 0 {
		heap_gc(vm)
		chunk = heap_alloc_chunk(&vm.heap)
		if chunk < 0 do return NULL_REF
	}
	for i in 0..<int(length) {
		vm.heap.int_chunks[chunk][i] = 0
	}
	obj := &vm.heap.objs[ref]
	obj.kind = .Int_Array
	obj.marked = false
	obj.class_id = -1
	obj.length = length
	obj.arr_off = chunk
	return ref
}

heap_new_ref_array :: proc "contextless" (vm: ^JVM, class_id: i32, length: i32) -> i32 {
	if length < 0 || length > MAX_ARRAY_CAP do return NULL_REF
	ref := heap_alloc_slot(vm)
	if ref == NULL_REF do return NULL_REF
	chunk := heap_alloc_chunk(&vm.heap)
	if chunk < 0 {
		heap_gc(vm)
		chunk = heap_alloc_chunk(&vm.heap)
		if chunk < 0 do return NULL_REF
	}
	for i in 0..<int(length) {
		vm.heap.ref_chunks[chunk][i] = NULL_REF
	}
	obj := &vm.heap.objs[ref]
	obj.kind = .Ref_Array
	obj.marked = false
	obj.class_id = class_id
	obj.length = length
	obj.arr_off = chunk
	return ref
}
