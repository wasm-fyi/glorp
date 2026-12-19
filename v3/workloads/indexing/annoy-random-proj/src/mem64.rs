pub const DIM: usize = 64;
pub const QUERY_SLOT: i32 = 4100;

#[link(wasm_import_module = "annoy64")]
extern "C" {
    fn slab64_reset();
    fn slab64_write_vec_f32(slot: i32, dim: i32, val: f32);
    fn slab64_read_vec_f32(slot: i32, dim: i32) -> f32;
    fn slab64_sqdist64(slot_a: i32, slot_b: i32) -> f32;
    fn slab64_dot64(slot_a: i32, slot_b: i32) -> f32;
    fn slab64_alloc_hp_slot() -> i32;
    fn slab64_alloc_node() -> i64;
    fn slab64_set_split_node(node_id: i64, left: i64, right: i64, hp_slot: i32, bias: f32);
    fn slab64_set_leaf_node(node_id: i64, leaf_off: i64, leaf_len: i32);
    fn slab64_leaf_cursor() -> i64;
    fn slab64_append_leaf_item(item_id: i32);
    fn slab64_get_node_is_leaf(node_id: i64) -> i32;
    fn slab64_get_node_left(node_id: i64) -> i64;
    fn slab64_get_node_right(node_id: i64) -> i64;
    fn slab64_get_node_leaf_off(node_id: i64) -> i64;
    fn slab64_get_node_hp_slot(node_id: i64) -> i32;
    fn slab64_get_node_leaf_len(node_id: i64) -> i32;
    fn slab64_get_node_bias(node_id: i64) -> f32;
    fn slab64_get_leaf_item(leaf_off: i64, idx: i32) -> i32;
    fn slab64_node_count() -> i64;
}

pub fn reset_slab() {
    unsafe { slab64_reset() }
}

pub fn write_slot(slot: i32, vec: &[f32; DIM]) {
    unsafe {
        for d in 0..DIM {
            slab64_write_vec_f32(slot, d as i32, vec[d]);
        }
    }
}

pub fn read_slot(slot: i32, out: &mut [f32; DIM]) {
    unsafe {
        for d in 0..DIM {
            out[d] = slab64_read_vec_f32(slot, d as i32);
        }
    }
}

#[inline]
pub fn sqdist_slots(slot_a: i32, slot_b: i32) -> f32 {
    unsafe { slab64_sqdist64(slot_a, slot_b) }
}

#[inline]
pub fn dot_slots(slot_a: i32, slot_b: i32) -> f32 {
    unsafe { slab64_dot64(slot_a, slot_b) }
}

pub fn alloc_hp_slot(normal: &[f32; DIM]) -> i32 {
    unsafe {
        let s = slab64_alloc_hp_slot();
        write_slot(s, normal);
        s
    }
}

pub fn alloc_node() -> i64 {
    unsafe { slab64_alloc_node() }
}

pub fn set_split_node(node_id: i64, left: i64, right: i64, hp_slot: i32, bias: f32) {
    unsafe { slab64_set_split_node(node_id, left, right, hp_slot, bias) }
}

pub fn set_leaf_node(node_id: i64, items: &[u32]) {
    unsafe {
        let off = slab64_leaf_cursor();
        for &it in items {
            slab64_append_leaf_item(it as i32);
        }
        slab64_set_leaf_node(node_id, off, items.len() as i32);
    }
}

#[inline]
pub fn node_is_leaf(node_id: i64) -> bool {
    unsafe { slab64_get_node_is_leaf(node_id) != 0 }
}

#[inline]
pub fn node_children(node_id: i64) -> (i64, i64, i32, f32) {
    unsafe {
        (
            slab64_get_node_left(node_id),
            slab64_get_node_right(node_id),
            slab64_get_node_hp_slot(node_id),
            slab64_get_node_bias(node_id),
        )
    }
}

#[inline]
pub fn node_leaf_slice(node_id: i64) -> (i64, i32) {
    unsafe { (slab64_get_node_leaf_off(node_id), slab64_get_node_leaf_len(node_id)) }
}

#[inline]
pub fn get_leaf_item(leaf_off: i64, idx: i32) -> u32 {
    unsafe { slab64_get_leaf_item(leaf_off, idx) as u32 }
}

pub fn total_nodes() -> i64 {
    unsafe { slab64_node_count() }
}
