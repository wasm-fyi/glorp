/// Sliding-window KV Cache Ring Buffer storing shared K and V tensors per KV head.
/// Layout: [kv_head][slot][head_dim] so each KV head's ring history is contiguous.
pub struct KVCacheRing {
  num_kv_heads : Int
  capacity : Int
  head_dim : Int
  k_buf : FixedArray[Double]
  v_buf : FixedArray[Double]
  pos_buf : FixedArray[Int]
  mut write_idx : Int
  mut valid_len : Int
}

pub fn KVCacheRing::new(num_kv_heads : Int, capacity : Int, head_dim : Int) -> KVCacheRing {
  let total = num_kv_heads * capacity * head_dim
  {
    num_kv_heads,
    capacity,
    head_dim,
    k_buf: FixedArray::make(total, 0.0),
    v_buf: FixedArray::make(total, 0.0),
    pos_buf: FixedArray::make(capacity, -1),
    write_idx: 0,
    valid_len: 0,
  }
}

pub fn KVCacheRing::slot_offset(self : KVCacheRing, kv_head : Int, slot : Int) -> Int {
  (kv_head * self.capacity + slot) * self.head_dim
}

pub fn KVCacheRing::push_step(
  self : KVCacheRing,
  pos : Int,
  k_step : FixedArray[Double],
  v_step : FixedArray[Double],
) -> Unit {
  let slot = self.write_idx
  let d = self.head_dim
  for kvh = 0; kvh < self.num_kv_heads; kvh = kvh + 1 {
    let dst_off = self.slot_offset(kvh, slot)
    let src_off = kvh * d
    for j = 0; j < d; j = j + 1 {
      self.k_buf[dst_off + j] = k_step[src_off + j]
      self.v_buf[dst_off + j] = v_step[src_off + j]
    }
  }
  self.pos_buf[slot] = pos
  let next_w = slot + 1
  self.write_idx = if next_w >= self.capacity { 0 } else { next_w }
  if self.valid_len < self.capacity {
    self.valid_len = self.valid_len + 1
  }
}
