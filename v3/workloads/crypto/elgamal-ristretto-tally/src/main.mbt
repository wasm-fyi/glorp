fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 1099511628211UL
  x = x ^ (x >> 31)
  x
}

fn hash_bytes(h_in : UInt64, b : Bytes) -> UInt64 {
  let mut h = h_in
  for i = 0; i < b.length(); i = i + 1 {
    h = mix64(h, b[i].to_uint64())
  }
  h
}

pub fn benchmark() -> UInt64 {
  let ctx = r255_make_consts()
  let g = r255_generator(ctx)

  // Build BSGS table with B=128, G_steps=128 (covers sums 0..16383)
  let bsgs = bsgs_build(ctx, g, 128, 128)

  let sk = 0x517cc1b727220a95UL
  let pk = r255_mul_u64(ctx, g, sk)

  let mut acc = 14695981039346656037UL

  // Run 4 deterministic homomorphic elections with rerandomization & BSGS tally recovery
  for round = 0; round < 4; round = round + 1 {
    let mut tally_ct = elgamal_encrypt(ctx, g, pk, 0UL, 0x1001UL + round.to_uint64())
    let mut expected_sum = 0

    for voter = 0; voter < 24; voter = voter + 1 {
      let raw = (round * 131 + voter * 47 + 19) % 500
      let vote = if voter % 7 == 0 { 0 } else { raw }
      expected_sum = expected_sum + vote

      let nonce = 0x9e3779b97f4a7c15UL ^ ((round * 1024 + voter).to_uint64() * 0xbf58476d1ce4e5b9UL)
      let mut ct = elgamal_encrypt(ctx, g, pk, vote.to_uint64(), nonce)
      if (voter & 3) == 2 {
        ct = elgamal_rerandomize(ctx, g, pk, ct, nonce ^ 0x94d049bb133111ebUL)
      }
      tally_ct = elgamal_add_tally(ctx, tally_ct, ct)
    }

    let decrypted_pt = elgamal_decrypt_point(ctx, sk, tally_ct)
    let recovered_sum = bsgs_solve(bsgs, decrypted_pt)
    if recovered_sum != expected_sum {
      return 0xDEAD0000UL | round.to_uint64()
    }

    acc = mix64(acc, recovered_sum.to_uint64())
    acc = hash_bytes(acc, r255_encode(ctx, tally_ct.c1))
    acc = hash_bytes(acc, r255_encode(ctx, tally_ct.c2))
  }

  // Negative check: out-of-range point should return -1 from BSGS
  let out_of_range = r255_mul_u64(ctx, g, 99999UL)
  if bsgs_solve(bsgs, out_of_range) != -1 {
    return 0xDEAD9999UL
  }

  let buf = @buffer.new()
  buf.write_uint64_le(acc)
  hash_bytes(acc, buf.to_bytes())
}
