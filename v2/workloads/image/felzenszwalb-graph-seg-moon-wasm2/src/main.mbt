// ============================================================================
// Exported Benchmark Entrypoint: Felzenszwalb Graph Segmentation on WasmGC
// ============================================================================

pub fn benchmark() -> UInt64 {
  let mut checksum = 14695981039346656037UL
  let scales : Array[(Double, Int)] = [(160.0, 45), (380.0, 80)]

  for scene_id = 0; scene_id < 2; scene_id = scene_id + 1 {
    let img = generate_scene(80, 80, scene_id)
    for s = 0; s < scales.length(); s = s + 1 {
      let (k_thresh, min_sz) = scales[s]
      let res = run_felzenszwalb(img, k_thresh, min_sz)
      checksum = fnv_mix(checksum, res.label_hash)
      checksum = fnv_mix(checksum, res.region_hash)
      checksum = fnv_mix(checksum, res.num_regions.to_uint64())
      checksum = fnv_mix(checksum, res.boundary_pixels.to_uint64())
      checksum = fnv_mix(checksum, res.rag_edges.to_uint64())
      checksum = fnv_mix(checksum, res.largest_region.to_uint64())
    }
  }

  checksum
}
