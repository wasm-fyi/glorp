///| GF(256) arithmetic (primitive polynomial x^8 + x^4 + x^3 + x^2 + 1 = 0x11D)
pub struct Gf256 {
  exp : FixedArray[Int]
  log : FixedArray[Int]
}

///|
pub fn Gf256::new() -> Gf256 {
  let exp = FixedArray::make(512, 0)
  let log = FixedArray::make(256, 0)
  let mut x = 1
  for i = 0; i < 255; i = i + 1 {
    exp[i] = x
    log[x] = i
    x = x << 1
    if (x & 0x100) != 0 {
      x = x ^ 0x11D
    }
  }
  for i = 255; i < 512; i = i + 1 {
    exp[i] = exp[i - 255]
  }
  { exp, log }
}

///|
pub fn Gf256::mul(self : Gf256, a : Int, b : Int) -> Int {
  if a == 0 || b == 0 {
    0
  } else {
    self.exp[self.log[a] + self.log[b]]
  }
}

///|
pub fn Gf256::div(self : Gf256, a : Int, b : Int) -> Int {
  if a == 0 {
    0
  } else if b == 0 {
    0
  } else {
    self.exp[(self.log[a] - self.log[b] + 255) % 255]
  }
}

///|
pub fn Gf256::pow_alpha(self : Gf256, p : Int) -> Int {
  let idx = ((p % 255) + 255) % 255
  self.exp[idx]
}

///|
pub fn Gf256::poly_eval(self : Gf256, poly : Array[Int], x : Int) -> Int {
  // Horner evaluation over coefficients [c_0, c_1, ..., c_d] where poly[0] is highest power
  let mut y = poly[0]
  for i = 1; i < poly.length(); i = i + 1 {
    y = self.mul(y, x) ^ poly[i]
  }
  y
}

///|
fn poly_mul(gf : Gf256, p : Array[Int], q : Array[Int]) -> Array[Int] {
  let r = Array::make(p.length() + q.length() - 1, 0)
  for i = 0; i < p.length(); i = i + 1 {
    for j = 0; j < q.length(); j = j + 1 {
      r[i + j] = r[i + j] ^ gf.mul(p[i], q[j])
    }
  }
  r
}

///|
fn poly_add(p : Array[Int], q : Array[Int]) -> Array[Int] {
  let len = if p.length() > q.length() { p.length() } else { q.length() }
  let r = Array::make(len, 0)
  for i = 0; i < p.length(); i = i + 1 {
    r[i + len - p.length()] = p[i]
  }
  for i = 0; i < q.length(); i = i + 1 {
    r[i + len - q.length()] = r[i + len - q.length()] ^ q[i]
  }
  r
}

///|
fn poly_scale(gf : Gf256, p : Array[Int], x : Int) -> Array[Int] {
  let r = Array::make(p.length(), 0)
  for i = 0; i < p.length(); i = i + 1 {
    r[i] = gf.mul(p[i], x)
  }
  r
}

///| Build RS generator polynomial of degree nsym
pub fn rs_generator_poly(gf : Gf256, nsym : Int) -> Array[Int] {
  let mut g = [1]
  for i = 0; i < nsym; i = i + 1 {
    g = poly_mul(gf, g, [1, gf.exp[i]])
  }
  g
}

///| Encode data bytes with nsym Reed-Solomon ECC bytes appended
pub fn rs_encode(gf : Gf256, data : Array[Int], nsym : Int) -> Array[Int] {
  let gen = rs_generator_poly(gf, nsym)
  let out = Array::make(data.length() + nsym, 0)
  for i = 0; i < data.length(); i = i + 1 {
    out[i] = data[i]
  }
  for i = 0; i < data.length(); i = i + 1 {
    let coef = out[i]
    if coef != 0 {
      for j = 1; j < gen.length(); j = j + 1 {
        out[i + j] = out[i + j] ^ gf.mul(gen[j], coef)
      }
    }
  }
  for i = 0; i < data.length(); i = i + 1 {
    out[i] = data[i]
  }
  out
}

///| Full Berlekamp-Massey + Chien search + Forney Reed-Solomon decoder
pub fn rs_decode(gf : Gf256, msg_in : Array[Int], nsym : Int) -> (Array[Int], Int) {
  let msg = msg_in.copy()
  let n = msg.length()

  // 1. Compute syndromes S_0 .. S_{nsym-1}; S_i = msg(alpha^i)
  let synd = Array::make(nsym, 0)
  let mut has_err = false
  for i = 0; i < nsym; i = i + 1 {
    let s = gf.poly_eval(msg, gf.exp[i])
    synd[i] = s
    if s != 0 {
      has_err = true
    }
  }
  if !has_err {
    return (msg, 0)
  }

  // 2. Berlekamp-Massey error locator polynomial Lambda(x) (ascending order: c_0 + c_1 x + ...)
  let mut err_loc = [1]
  let mut old_loc = [1]
  for i = 0; i < nsym; i = i + 1 {
    let mut delta = synd[i]
    for j = 1; j < err_loc.length(); j = j + 1 {
      delta = delta ^ gf.mul(err_loc[err_loc.length() - 1 - j], synd[i - j])
    }
    old_loc.push(0)
    if delta != 0 {
      if old_loc.length() > err_loc.length() {
        let new_loc = poly_scale(gf, old_loc, delta)
        old_loc = poly_scale(gf, err_loc, gf.div(1, delta))
        err_loc = new_loc
      }
      err_loc = poly_add(err_loc, poly_scale(gf, old_loc, delta))
    }
  }

  // Strip leading zeros
  let mut lead = 0
  while lead < err_loc.length() && err_loc[lead] == 0 {
    lead = lead + 1
  }
  let sigma : Array[Int] = []
  for i = lead; i < err_loc.length(); i = i + 1 {
    sigma.push(err_loc[i])
  }
  let num_err = sigma.length() - 1
  if num_err <= 0 || num_err * 2 > nsym {
    return (msg, -1)
  }

  // 3. Chien search for roots of sigma (evaluating in reverse order so poly_eval works directly)
  let sigma_rev = sigma.rev()
  let err_pos : Array[Int] = []
  for i = 0; i < n; i = i + 1 {
    // Evaluate sigma_rev at alpha^i; root corresponds to position n - 1 - i
    if gf.poly_eval(sigma, gf.pow_alpha(i)) == 0 {
      err_pos.push(n - 1 - i)
    }
  }
  if err_pos.length() != num_err {
    return (msg, -1)
  }

  // 4. Forney algorithm: error evaluator Omega(x) = (S(x) * Lambda(x)) mod x^nsym
  // Build S(x) in descending power order for poly_mul: [S_{nsym-1}, ..., S_0]
  let synd_desc = Array::make(nsym, 0)
  for i = 0; i < nsym; i = i + 1 {
    synd_desc[i] = synd[nsym - 1 - i]
  }
  let prod = poly_mul(gf, synd_desc, sigma)
  let omega : Array[Int] = []
  let start_om = prod.length() - nsym
  for i = start_om; i < prod.length(); i = i + 1 {
    omega.push(prod[i])
  }

  // Formal derivative of sigma_rev (ascending order): sigma'(x) = sum_{k odd} c_k x^{k-1}
  let sigma_asc = sigma_rev
  let deriv_asc : Array[Int] = []
  for i = 1; i < sigma_asc.length(); i = i + 1 {
    if (i & 1) == 1 {
      deriv_asc.push(sigma_asc[i])
    } else {
      deriv_asc.push(0)
    }
  }
  let deriv_desc = deriv_asc.rev()

  for k = 0; k < err_pos.length(); k = k + 1 {
    let pos = err_pos[k]
    let x_inv = gf.pow_alpha(-(n - 1 - pos)) // X_k^-1 = alpha^(-(n-1-pos))
    let y_num = gf.poly_eval(omega, x_inv)
    let y_den = gf.poly_eval(deriv_desc, x_inv)
    if y_den == 0 {
      return (msg, -1)
    }
    let mag = gf.div(y_num, y_den)
    msg[pos] = msg[pos] ^ mag
  }

  (msg, num_err)
}
