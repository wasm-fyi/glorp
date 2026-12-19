#include "hypertable.h"
#include "lz4.h"
#include <string.h>
#include <wasm_simd128.h>

static inline uint64_t make_bt_key(uint32_t device_id, int64_t ts) {
  return ((uint64_t)device_id << 48) | ((uint64_t)ts & 0x0000FFFFFFFFFFFFULL);
}

static BtNode *alloc_bt_node(bool is_leaf) {
  BtNode *n = (BtNode *)glorp_calloc(1, sizeof(BtNode));
  n->is_leaf = is_leaf;
  return n;
}

static TimeChunk *get_or_create_chunk(Hypertable *ht, int64_t ts) {
  int64_t chunk_start = (ts / CHUNK_DURATION_MS) * CHUNK_DURATION_MS;
  for (int32_t i = 0; i < ht->num_chunks; i++) {
    if (ht->chunks[i].t_start == chunk_start) {
      return &ht->chunks[i];
    }
  }
  if (ht->num_chunks >= MAX_CHUNKS) __builtin_trap();
  TimeChunk *c = &ht->chunks[ht->num_chunks];
  memset(c, 0, sizeof(*c));
  c->chunk_id = ht->num_chunks++;
  c->t_start = chunk_start;
  c->t_end = chunk_start + CHUNK_DURATION_MS;
  c->root = alloc_bt_node(true);
  c->first_leaf = c->root;
  return c;
}

static void btree_split_child(BtNode *parent, int32_t idx, BtNode *child) {
  BtNode *right = alloc_bt_node(child->is_leaf);
  int32_t mid = BT_ORDER / 2;

  if (child->is_leaf) {
    right->count = (uint16_t)(child->count - mid);
    for (int32_t j = 0; j < right->count; j++) {
      right->keys[j] = child->keys[mid + j];
      right->samples[j] = child->samples[mid + j];
    }
    child->count = (uint16_t)mid;
    right->next_leaf = child->next_leaf;
    child->next_leaf = right;

    for (int32_t j = parent->count; j >= idx + 1; j--) {
      parent->children[j + 1] = parent->children[j];
    }
    parent->children[idx + 1] = right;
    for (int32_t j = (int32_t)parent->count - 1; j >= idx; j--) {
      parent->keys[j + 1] = parent->keys[j];
    }
    parent->keys[idx] = right->keys[0];
    parent->count++;
  } else {
    right->count = (uint16_t)(child->count - mid - 1);
    for (int32_t j = 0; j < right->count; j++) {
      right->keys[j] = child->keys[mid + 1 + j];
    }
    for (int32_t j = 0; j <= right->count; j++) {
      right->children[j] = child->children[mid + 1 + j];
    }
    uint64_t up_key = child->keys[mid];
    child->count = (uint16_t)mid;

    for (int32_t j = parent->count; j >= idx + 1; j--) {
      parent->children[j + 1] = parent->children[j];
    }
    parent->children[idx + 1] = right;
    for (int32_t j = (int32_t)parent->count - 1; j >= idx; j--) {
      parent->keys[j + 1] = parent->keys[j];
    }
    parent->keys[idx] = up_key;
    parent->count++;
  }
}

static void btree_insert_nonfull(BtNode *n, uint64_t k, const TsSample *s) {
  int32_t i = (int32_t)n->count - 1;
  if (n->is_leaf) {
    while (i >= 0 && n->keys[i] > k) {
      n->keys[i + 1] = n->keys[i];
      n->samples[i + 1] = n->samples[i];
      i--;
    }
    n->keys[i + 1] = k;
    n->samples[i + 1] = *s;
    n->count++;
  } else {
    while (i >= 0 && n->keys[i] > k) i--;
    i++;
    if (n->children[i]->count == BT_ORDER) {
      btree_split_child(n, i, n->children[i]);
      if (k >= n->keys[i]) i++;
    }
    btree_insert_nonfull(n->children[i], k, s);
  }
}

static void chunk_btree_insert(TimeChunk *c, const TsSample *s) {
  uint64_t k = make_bt_key(s->device_id, s->ts);
  BtNode *r = c->root;
  if (r->count == BT_ORDER) {
    BtNode *new_root = alloc_bt_node(false);
    new_root->children[0] = r;
    btree_split_child(new_root, 0, r);
    int32_t i = (k >= new_root->keys[0]) ? 1 : 0;
    btree_insert_nonfull(new_root->children[i], k, s);
    c->root = new_root;
  } else {
    btree_insert_nonfull(r, k, s);
  }
  c->row_count++;
}

static void free_btree_nodes(BtNode *n) {
  if (!n) return;
  if (!n->is_leaf) {
    for (uint16_t i = 0; i <= n->count; i++) {
      free_btree_nodes(n->children[i]);
    }
  }
  glorp_free(n);
}

static void decompress_chunk_to_btree(Hypertable *ht, TimeChunk *c) {
  if (!c->is_compressed) return;
  uint8_t *raw = (uint8_t *)glorp_malloc((size_t)c->raw_bytes);
  int dec = LZ4_decompress_safe((const char *)c->lz4_buf, (char *)raw, c->lz4_bytes, c->raw_bytes);
  if (dec != c->raw_bytes) __builtin_trap();

  uint32_t n = c->row_count;
  const int64_t *ts_col = (const int64_t *)raw;
  const uint32_t *dev_col = (const uint32_t *)(raw + n * sizeof(int64_t));
  const int32_t *val_col = (const int32_t *)(raw + n * (sizeof(int64_t) + sizeof(uint32_t)));

  c->root = alloc_bt_node(true);
  c->first_leaf = c->root;
  c->row_count = 0;
  for (uint32_t i = 0; i < n; i++) {
    TsSample s = {ts_col[i], dev_col[i], val_col[i]};
    chunk_btree_insert(c, &s);
  }

  glorp_free(raw);
  glorp_free(c->lz4_buf);
  c->lz4_buf = NULL;
  c->lz4_bytes = 0;
  c->raw_bytes = 0;
  c->is_compressed = false;
  ht->decompressions++;
}

void hypertable_init(Hypertable *ht) {
  memset(ht, 0, sizeof(*ht));
}

void hypertable_insert(Hypertable *ht, ContinuousAgg *cagg, const TsSample *s) {
  TimeChunk *c = get_or_create_chunk(ht, s->ts);
  if (c->is_compressed) {
    /* Late-arriving data into a compressed chunk triggers transparent decompress */
    decompress_chunk_to_btree(ht, c);
  }
  chunk_btree_insert(c, s);
  ht->total_inserts++;
  if (s->ts <= cagg->watermark_ts) {
    cagg_mark_dirty(cagg, s->ts);
  }
}

int32_t hypertable_compress_older_than(Hypertable *ht, int64_t cutoff_ts) {
  int32_t compressed_now = 0;
  for (int32_t i = 0; i < ht->num_chunks; i++) {
    TimeChunk *c = &ht->chunks[i];
    if (c->is_compressed || c->row_count == 0 || c->t_end > cutoff_ts) continue;

    uint32_t n = c->row_count;
    int32_t raw_bytes = (int32_t)(n * (sizeof(int64_t) + sizeof(uint32_t) + sizeof(int32_t)));
    uint8_t *raw = (uint8_t *)glorp_malloc((size_t)raw_bytes);

    int64_t *ts_col = (int64_t *)raw;
    uint32_t *dev_col = (uint32_t *)(raw + n * sizeof(int64_t));
    int32_t *val_col = (int32_t *)(raw + n * (sizeof(int64_t) + sizeof(uint32_t)));

    /* Columnarize in B+Tree leaf order (grouped by device_id, sorted by ts -> high LZ4 ratio) */
    uint32_t idx = 0;
    for (BtNode *leaf = c->first_leaf; leaf != NULL; leaf = leaf->next_leaf) {
      for (uint16_t j = 0; j < leaf->count; j++) {
        ts_col[idx] = leaf->samples[j].ts;
        dev_col[idx] = leaf->samples[j].device_id;
        val_col[idx] = leaf->samples[j].value;
        idx++;
      }
    }
    if (idx != n) __builtin_trap();

    int bound = LZ4_compressBound(raw_bytes);
    uint8_t *dst = (uint8_t *)glorp_malloc((size_t)bound);
    int cbytes = LZ4_compress_default((const char *)raw, (char *)dst, raw_bytes, bound);
    if (cbytes <= 0) __builtin_trap();

    glorp_free(raw);
    free_btree_nodes(c->root);
    c->root = NULL;
    c->first_leaf = NULL;
    c->lz4_buf = dst;
    c->lz4_bytes = cbytes;
    c->raw_bytes = raw_bytes;
    c->is_compressed = true;
    ht->compressions++;
    compressed_now++;
  }
  return compressed_now;
}

/* Tail-recursive B+Tree leaf scanner using Wasm 3.0 relaxed_laneselect */
static uint32_t btree_scan_tail(
    const BtNode *leaf,
    int64_t win_start,
    int64_t win_end,
    TsSample *out_buf,
    uint32_t out_cnt,
    uint32_t max_out) {
  if (!leaf) return out_cnt;

  uint16_t n = leaf->count;
  uint16_t i = 0;
  /* Filter 4 timestamps at a time with Wasm 3.0 relaxed_laneselect */
  const v128_t ones = wasm_i32x4_splat(1);
  const v128_t zeros = wasm_i32x4_splat(0);
  const v128_t v_lo = wasm_i32x4_splat((int32_t)(win_start >> 10));
  const v128_t v_hi = wasm_i32x4_splat((int32_t)(win_end >> 10));

  while (i + 4 <= n) {
    v128_t v_ts = wasm_i32x4_make(
        (int32_t)(leaf->samples[i + 0].ts >> 10),
        (int32_t)(leaf->samples[i + 1].ts >> 10),
        (int32_t)(leaf->samples[i + 2].ts >> 10),
        (int32_t)(leaf->samples[i + 3].ts >> 10));
    /* Coarse SIMD bounding with relaxed_laneselect, followed by exact 64-bit check */
    v128_t m_ge = wasm_i32x4_ge(v_ts, v_lo);
    v128_t m_le = wasm_i32x4_le(v_ts, v_hi);
    v128_t m_coarse = wasm_i32x4_relaxed_laneselect(m_le, zeros, m_ge);
    v128_t m_flags = wasm_i32x4_relaxed_laneselect(ones, zeros, m_coarse);
    int32_t flags[4];
    wasm_v128_store(flags, m_flags);
    for (int lane = 0; lane < 4; lane++) {
      if (flags[lane] != 0) {
        const TsSample *s = &leaf->samples[i + lane];
        if (s->ts >= win_start && s->ts < win_end && out_cnt < max_out) {
          out_buf[out_cnt++] = *s;
        }
      }
    }
    i += 4;
  }

  while (i < n) {
    const TsSample *s = &leaf->samples[i];
    if (s->ts >= win_start && s->ts < win_end && out_cnt < max_out) {
      out_buf[out_cnt++] = *s;
    }
    i++;
  }

  __attribute__((musttail)) return btree_scan_tail(
      leaf->next_leaf, win_start, win_end, out_buf, out_cnt, max_out);
}

uint32_t chunk_scan_range(
    Hypertable *ht,
    TimeChunk *c,
    int64_t win_start,
    int64_t win_end,
    TsSample *out_buf,
    uint32_t max_out) {
  if (c->t_end <= win_start || c->t_start >= win_end || c->row_count == 0) {
    return 0;
  }
  if (!c->is_compressed) {
    return btree_scan_tail(c->first_leaf, win_start, win_end, out_buf, 0, max_out);
  }

  /* Decompress LZ4 columnar chunk on-the-fly for read without altering chunk state */
  uint8_t *raw = (uint8_t *)glorp_malloc((size_t)c->raw_bytes);
  int dec = LZ4_decompress_safe((const char *)c->lz4_buf, (char *)raw, c->lz4_bytes, c->raw_bytes);
  if (dec != c->raw_bytes) __builtin_trap();
  ht->decompressions++;

  uint32_t n = c->row_count;
  const int64_t *ts_col = (const int64_t *)raw;
  const uint32_t *dev_col = (const uint32_t *)(raw + n * sizeof(int64_t));
  const int32_t *val_col = (const int32_t *)(raw + n * (sizeof(int64_t) + sizeof(uint32_t)));

  uint32_t out_cnt = 0;
  for (uint32_t i = 0; i < n; i++) {
    if (ts_col[i] >= win_start && ts_col[i] < win_end && out_cnt < max_out) {
      out_buf[out_cnt].ts = ts_col[i];
      out_buf[out_cnt].device_id = dev_col[i];
      out_buf[out_cnt].value = val_col[i];
      out_cnt++;
    }
  }
  glorp_free(raw);
  return out_cnt;
}
