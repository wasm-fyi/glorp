// Benchmark entrypoint: JWKS Key-Ring Manager & Rotation Overlap Cache

pub fn benchmark() -> UInt64 {
  let cache = KeyRingCache::new(5, 600L)
  let mut acc = 0xcbf29ce484222325UL

  // Epoch 1: t = 1700001000 (4 valid keys loaded, 1 rejected for alg mismatch)
  let loaded1 = cache.ingest_jwks(get_jwks_epoch1(), 1700001000L)
  acc = mix64(acc ^ loaded1.to_uint64())

  let hdr_ec1 = encode_base64url("{\"alg\":\"ES256\",\"kid\":\"edge-ec-2026-01\",\"typ\":\"JWT\"}")
  let hdr_ec384 = encode_base64url("{\"alg\":\"ES384\",\"kid\":\"edge-ec384-2026-01\",\"typ\":\"JWT\"}")
  let hdr_ed1 = encode_base64url("{\"alg\":\"EdDSA\",\"kid\":\"edge-ed-2026-01\",\"typ\":\"JWT\"}")
  let hdr_rsa1 = encode_base64url("{\"alg\":\"RS256\",\"kid\":\"edge-rsa-2026-01\",\"typ\":\"JWT\"}")
  let hdr_ec2 = encode_base64url("{\"alg\":\"ES256\",\"kid\":\"edge-ec-2026-02\",\"typ\":\"JWT\"}")
  let hdr_ed2 = encode_base64url("{\"alg\":\"EdDSA\",\"kid\":\"edge-ed-2026-02\",\"typ\":\"JWT\"}")
  let hdr_rsa2 = encode_base64url("{\"alg\":\"PS256\",\"kid\":\"edge-rsa-2026-02\",\"typ\":\"JWT\"}")
  let hdr_downgrade = encode_base64url("{\"alg\":\"RS256\",\"kid\":\"edge-ec-2026-02\",\"typ\":\"JWT\"}")
  let hdr_missing = encode_base64url("{\"alg\":\"ES256\",\"kid\":\"ghost-key\",\"typ\":\"JWT\"}")

  let headers_e1 : Array[String] = [hdr_ec1, hdr_ec384, hdr_ed1, hdr_rsa1, hdr_missing]
  let mut ok_verifies = 0
  let mut err_verifies = 0

  for round = 0; round < 32; round = round + 1 {
    let t = 1700001000L + (round * 60).to_int64()
    for i = 0; i < headers_e1.length(); i = i + 1 {
      try {
        let fp = cache.verify_jwt_header(headers_e1[i], t)
        acc = mix64(acc ^ fp)
        ok_verifies = ok_verifies + 1
      } catch {
        _ => {
          err_verifies = err_verifies + 1
          acc = mix64(acc ^ 0xdeadbeefUL)
        }
      }
    }
  }

  // Epoch 2 rotation at t = 1700003400 (overlap window: old expires at 3600, grace until 4200)
  let loaded2 = cache.ingest_jwks(get_jwks_epoch2(), 1700003400L)
  acc = mix64(acc ^ loaded2.to_uint64())

  // Mix of new rotated keys, old keys within grace window, alg-downgrade attack, and post-grace expiry
  let headers_e2 : Array[String] = [
    hdr_ec2, hdr_ed2, hdr_rsa2, hdr_ec1, hdr_ed1, hdr_downgrade, hdr_ec384,
  ]
  for step = 0; step < 24; step = step + 1 {
    let t = 1700003450L + (step * 45).to_int64()
    for i = 0; i < headers_e2.length(); i = i + 1 {
      try {
        let fp = cache.verify_jwt_header(headers_e2[i], t)
        acc = mix64(acc ^ fp)
        ok_verifies = ok_verifies + 1
      } catch {
        _ => {
          err_verifies = err_verifies + 1
          acc = mix64(acc ^ 0xbad00001UL ^ t.reinterpret_as_uint64())
        }
      }
    }
  }

  // Sanity invariants
  if loaded1 != 4 || loaded2 != 3 || cache.grace_hits < 2 || cache.evictions < 2 || cache.rejected < 3 {
    abort("unexpected JWKS cache rotation metrics")
  }
  if ok_verifies < 150 || err_verifies < 40 {
    abort("unexpected JWT verify counts")
  }

  acc = mix64(acc ^ ok_verifies.to_uint64())
  acc = mix64(acc ^ err_verifies.to_uint64())
  acc = mix64(acc ^ cache.grace_hits.to_uint64())
  acc = mix64(acc ^ cache.evictions.to_uint64())
  acc = mix64(acc ^ cache.rejected.to_uint64())
  acc
}
