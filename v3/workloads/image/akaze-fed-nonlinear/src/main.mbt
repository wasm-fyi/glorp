pub fn benchmark() -> UInt64 {
  let img1 = synthesize_akaze_scene(0.0, 0.0, 0.0)
  let img2 = synthesize_akaze_scene(1.4, -0.9, 0.14)

  let pyr1 = build_nonlinear_pyramid(img1, 3, 3)
  let pyr2 = build_nonlinear_pyramid(img2, 3, 3)

  let kps1 = detect_keypoints(pyr1, 1.0e-5, 48)
  let kps2 = detect_keypoints(pyr2, 1.0e-5, 48)

  if kps1.length() < 8 || kps2.length() < 8 || pyr1.fed_steps_total < 4 {
    return 0xDEAD0001UL | kps1.length().to_uint64()
  }

  let (good_matches, total_dist) = match_keypoints_nn(kps1, kps2)

  // Serialize keypoint features and M-LDB binary descriptors via moonbitlang/core/buffer
  let buf = @buffer.new()
  buf.write_int_le(kps1.length())
  buf.write_int_le(kps2.length())
  buf.write_int_le(pyr1.fed_steps_total)
  buf.write_int_le(good_matches)
  buf.write_int_le(total_dist)

  let mut hash = 14695981039346656037UL
  hash = fnv_u64(hash, m_round_i(pyr1.contrast_k * 100000.0).to_uint64())

  for i = 0; i < kps1.length(); i = i + 1 {
    let kp = kps1[i]
    hash = fnv_u64(hash, m_round_i(kp.x * 1000.0).to_uint64())
    hash = fnv_u64(hash, m_round_i(kp.y * 1000.0).to_uint64())
    hash = fnv_u64(hash, m_round_i(kp.size * 1000.0).to_uint64())
    hash = fnv_u64(hash, m_round_i(kp.angle * 10000.0).to_uint64())
    hash = fnv_u64(hash, m_round_i(kp.response * 1000000.0).to_uint64())
    hash = fnv_u64(hash, kp.octave.to_uint64())
    hash = fnv_u64(hash, pyr1.levels[kp.level_idx].sublevel.to_uint64())
    for w = 0; w < 8; w = w + 1 {
      hash = fnv_u64(hash, kp.desc[w])
    }
  }

  let bytes = buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    hash = fnv_u64(hash, bytes[i].to_uint64())
  }
  hash
}
