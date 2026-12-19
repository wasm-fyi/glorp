/// Additive Homomorphic ElGamal Ciphertext over Ristretto255 (WasmGC struct)
priv struct ElGamalCiphertext {
  c1 : R255Point
  c2 : R255Point
}

/// Baby-Step Giant-Step Lookup Table stored in WasmGC HashMap[Bytes, Int]
priv struct BsgsTable {
  ctx : R255Consts
  baby_steps : Int
  giant_steps : Int
  giant_step_pt : R255Point
  table : @hashmap.HashMap[Bytes, Int]
}

fn bsgs_build(ctx : R255Consts, g : R255Point, baby_steps : Int, giant_steps : Int) -> BsgsTable {
  let table : @hashmap.HashMap[Bytes, Int] = @hashmap.HashMap::new(capacity=baby_steps * 2)
  let mut cur = r255_identity()
  for j = 0; j < baby_steps; j = j + 1 {
    let key = r255_encode(ctx, cur)
    table[key] = j
    cur = r255_add(ctx, cur, g)
  }
  let giant_step_pt = r255_neg(cur) // -(baby_steps * G)
  { ctx, baby_steps, giant_steps, giant_step_pt, table }
}

fn bsgs_solve(self : BsgsTable, target : R255Point) -> Int {
  let mut cur = target
  for i = 0; i < self.giant_steps; i = i + 1 {
    let key = r255_encode(self.ctx, cur)
    match self.table.get(key) {
      Some(j) => return i * self.baby_steps + j
      None => ()
    }
    cur = r255_add(self.ctx, cur, self.giant_step_pt)
  }
  -1
}

fn elgamal_encrypt(
  ctx : R255Consts,
  g : R255Point,
  pk : R255Point,
  value : UInt64,
  nonce : UInt64,
) -> ElGamalCiphertext {
  let c1 = r255_mul_u64(ctx, g, nonce)
  let m_pt = r255_mul_u64(ctx, g, value)
  let r_pk = r255_mul_u64(ctx, pk, nonce)
  let c2 = r255_add(ctx, r_pk, m_pt)
  { c1, c2 }
}

fn elgamal_add_tally(
  ctx : R255Consts,
  acc : ElGamalCiphertext,
  ballot : ElGamalCiphertext,
) -> ElGamalCiphertext {
  {
    c1: r255_add(ctx, acc.c1, ballot.c1),
    c2: r255_add(ctx, acc.c2, ballot.c2),
  }
}

fn elgamal_rerandomize(
  ctx : R255Consts,
  g : R255Point,
  pk : R255Point,
  ct : ElGamalCiphertext,
  rerand_nonce : UInt64,
) -> ElGamalCiphertext {
  let zero_ct = elgamal_encrypt(ctx, g, pk, 0UL, rerand_nonce)
  elgamal_add_tally(ctx, ct, zero_ct)
}

fn elgamal_decrypt_point(
  ctx : R255Consts,
  sk : UInt64,
  ct : ElGamalCiphertext,
) -> R255Point {
  let shared = r255_mul_u64(ctx, ct.c1, sk)
  r255_sub(ctx, ct.c2, shared)
}
