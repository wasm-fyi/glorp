pub struct CoreTokens {
  lit : Int
  branch : Int
  zbranch : Int
  exit_tok : Int
  halt_tok : Int
  do_tok : Int
  loop_tok : Int
  plus_loop_tok : Int
  leave_tok : Int
}

fn w_lit(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp] = vm.code[pc + 1]
  (sp + 1, rp, pc + 2)
}

fn w_branch(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  (sp, rp, vm.code[pc + 1])
}

fn w_zbranch(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let cond = vm.dstack[sp - 1]
  if cond == 0 {
    (sp - 1, rp, vm.code[pc + 1])
  } else {
    (sp - 1, rp, pc + 2)
  }
}

fn w_exit(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  if rp <= 0 {
    vm.halted = true
    (sp, 0, pc + 1)
  } else {
    let ret_pc = vm.rstack[rp - 1]
    (sp, rp - 1, ret_pc)
  }
}

fn w_halt(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.halted = true
  (sp, rp, pc + 1)
}

fn w_dup(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp] = vm.dstack[sp - 1]
  (sp + 1, rp, pc + 1)
}

fn w_drop(_vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  (sp - 1, rp, pc + 1)
}

fn w_swap(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let a = vm.dstack[sp - 2]
  let b = vm.dstack[sp - 1]
  vm.dstack[sp - 2] = b
  vm.dstack[sp - 1] = a
  (sp, rp, pc + 1)
}

fn w_over(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp] = vm.dstack[sp - 2]
  (sp + 1, rp, pc + 1)
}

fn w_rot(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let a = vm.dstack[sp - 3]
  let b = vm.dstack[sp - 2]
  let c = vm.dstack[sp - 1]
  vm.dstack[sp - 3] = b
  vm.dstack[sp - 2] = c
  vm.dstack[sp - 1] = a
  (sp, rp, pc + 1)
}

fn w_nrot(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let a = vm.dstack[sp - 3]
  let b = vm.dstack[sp - 2]
  let c = vm.dstack[sp - 1]
  vm.dstack[sp - 3] = c
  vm.dstack[sp - 2] = a
  vm.dstack[sp - 1] = b
  (sp, rp, pc + 1)
}

fn w_nip(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = vm.dstack[sp - 1]
  (sp - 1, rp, pc + 1)
}

fn w_tuck(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let a = vm.dstack[sp - 2]
  let b = vm.dstack[sp - 1]
  vm.dstack[sp - 2] = b
  vm.dstack[sp - 1] = a
  vm.dstack[sp] = b
  (sp + 1, rp, pc + 1)
}

fn w_2dup(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp] = vm.dstack[sp - 2]
  vm.dstack[sp + 1] = vm.dstack[sp - 1]
  (sp + 2, rp, pc + 1)
}

fn w_2drop(_vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  (sp - 2, rp, pc + 1)
}

fn w_pick(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let n = vm.dstack[sp - 1]
  vm.dstack[sp - 1] = vm.dstack[sp - 2 - n]
  (sp, rp, pc + 1)
}

fn w_to_r(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.rstack[rp] = vm.dstack[sp - 1]
  (sp - 1, rp + 1, pc + 1)
}

fn w_from_r(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp] = vm.rstack[rp - 1]
  (sp + 1, rp - 1, pc + 1)
}

fn w_r_fetch(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp] = vm.rstack[rp - 1]
  (sp + 1, rp, pc + 1)
}

fn w_add(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = vm.dstack[sp - 2] + vm.dstack[sp - 1]
  (sp - 1, rp, pc + 1)
}

fn w_sub(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = vm.dstack[sp - 2] - vm.dstack[sp - 1]
  (sp - 1, rp, pc + 1)
}

fn w_mul(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = vm.dstack[sp - 2] * vm.dstack[sp - 1]
  (sp - 1, rp, pc + 1)
}

fn w_div(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let b = vm.dstack[sp - 1]
  vm.dstack[sp - 2] = if b == 0 { 0 } else { vm.dstack[sp - 2] / b }
  (sp - 1, rp, pc + 1)
}

fn w_mod(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let b = vm.dstack[sp - 1]
  vm.dstack[sp - 2] = if b == 0 { 0 } else { vm.dstack[sp - 2] % b }
  (sp - 1, rp, pc + 1)
}

fn w_divmod(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let a = vm.dstack[sp - 2]
  let b = vm.dstack[sp - 1]
  if b == 0 {
    vm.dstack[sp - 2] = 0
    vm.dstack[sp - 1] = 0
  } else {
    vm.dstack[sp - 2] = a % b
    vm.dstack[sp - 1] = a / b
  }
  (sp, rp, pc + 1)
}

fn w_negate(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 1] = -vm.dstack[sp - 1]
  (sp, rp, pc + 1)
}

fn w_abs(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let v = vm.dstack[sp - 1]
  vm.dstack[sp - 1] = if v < 0 { -v } else { v }
  (sp, rp, pc + 1)
}

fn w_1plus(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 1] = vm.dstack[sp - 1] + 1
  (sp, rp, pc + 1)
}

fn w_1minus(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 1] = vm.dstack[sp - 1] - 1
  (sp, rp, pc + 1)
}

fn w_2mul(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 1] = vm.dstack[sp - 1] << 1
  (sp, rp, pc + 1)
}

fn w_2div(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 1] = vm.dstack[sp - 1] >> 1
  (sp, rp, pc + 1)
}

fn w_lshift(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let shift = vm.dstack[sp - 1] & 31
  vm.dstack[sp - 2] = vm.dstack[sp - 2] << shift
  (sp - 1, rp, pc + 1)
}

fn w_rshift(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let shift = vm.dstack[sp - 1] & 31
  let u = vm.dstack[sp - 2].reinterpret_as_uint()
  vm.dstack[sp - 2] = (u >> shift).reinterpret_as_int()
  (sp - 1, rp, pc + 1)
}

fn w_and(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = vm.dstack[sp - 2] & vm.dstack[sp - 1]
  (sp - 1, rp, pc + 1)
}

fn w_or(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = vm.dstack[sp - 2] | vm.dstack[sp - 1]
  (sp - 1, rp, pc + 1)
}

fn w_xor(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = vm.dstack[sp - 2] ^ vm.dstack[sp - 1]
  (sp - 1, rp, pc + 1)
}

fn w_invert(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 1] = vm.dstack[sp - 1].lnot()
  (sp, rp, pc + 1)
}

fn w_min(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let a = vm.dstack[sp - 2]
  let b = vm.dstack[sp - 1]
  vm.dstack[sp - 2] = if a < b { a } else { b }
  (sp - 1, rp, pc + 1)
}

fn w_max(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let a = vm.dstack[sp - 2]
  let b = vm.dstack[sp - 1]
  vm.dstack[sp - 2] = if a > b { a } else { b }
  (sp - 1, rp, pc + 1)
}

fn w_eq(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = if vm.dstack[sp - 2] == vm.dstack[sp - 1] { -1 } else { 0 }
  (sp - 1, rp, pc + 1)
}

fn w_neq(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = if vm.dstack[sp - 2] != vm.dstack[sp - 1] { -1 } else { 0 }
  (sp - 1, rp, pc + 1)
}

fn w_lt(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = if vm.dstack[sp - 2] < vm.dstack[sp - 1] { -1 } else { 0 }
  (sp - 1, rp, pc + 1)
}

fn w_gt(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 2] = if vm.dstack[sp - 2] > vm.dstack[sp - 1] { -1 } else { 0 }
  (sp - 1, rp, pc + 1)
}

fn w_zeq(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 1] = if vm.dstack[sp - 1] == 0 { -1 } else { 0 }
  (sp, rp, pc + 1)
}

fn w_zlt(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 1] = if vm.dstack[sp - 1] < 0 { -1 } else { 0 }
  (sp, rp, pc + 1)
}

fn w_zgt(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp - 1] = if vm.dstack[sp - 1] > 0 { -1 } else { 0 }
  (sp, rp, pc + 1)
}

fn w_fetch(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let addr = vm.dstack[sp - 1] & 4095
  vm.dstack[sp - 1] = vm.mem[addr]
  (sp, rp, pc + 1)
}

fn w_store(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let addr = vm.dstack[sp - 1] & 4095
  vm.mem[addr] = vm.dstack[sp - 2]
  (sp - 2, rp, pc + 1)
}

fn w_plus_store(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let addr = vm.dstack[sp - 1] & 4095
  vm.mem[addr] = vm.mem[addr] + vm.dstack[sp - 2]
  (sp - 2, rp, pc + 1)
}

fn w_cfetch(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let byte_addr = vm.dstack[sp - 1]
  let word_idx = (byte_addr >> 2) & 4095
  let shift = (byte_addr & 3) * 8
  vm.dstack[sp - 1] = (vm.mem[word_idx] >> shift) & 0xFF
  (sp, rp, pc + 1)
}

fn w_cstore(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let byte_addr = vm.dstack[sp - 1]
  let word_idx = (byte_addr >> 2) & 4095
  let shift = (byte_addr & 3) * 8
  let mask = (0xFF << shift).lnot()
  let val = vm.dstack[sp - 2] & 0xFF
  vm.mem[word_idx] = (vm.mem[word_idx] & mask) | (val << shift)
  (sp - 2, rp, pc + 1)
}

fn w_sext8(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let b = vm.dstack[sp - 1] & 0xFF
  vm.dstack[sp - 1] = if (b & 0x80) != 0 { b | -256 } else { b }
  (sp, rp, pc + 1)
}

fn w_do(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  // stack: ( limit index -- ) -> rstack: push limit, index
  let index = vm.dstack[sp - 1]
  let limit = vm.dstack[sp - 2]
  vm.rstack[rp] = limit
  vm.rstack[rp + 1] = index
  (sp - 2, rp + 2, pc + 1)
}

fn w_loop(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let idx = vm.rstack[rp - 1] + 1
  let limit = vm.rstack[rp - 2]
  if idx < limit {
    vm.rstack[rp - 1] = idx
    (sp, rp, vm.code[pc + 1])
  } else {
    (sp, rp - 2, pc + 2)
  }
}

fn w_plus_loop(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  let step = vm.dstack[sp - 1]
  let prev = vm.rstack[rp - 1]
  let limit = vm.rstack[rp - 2]
  let idx = prev + step
  let cont = if step >= 0 { idx < limit } else { idx >= limit }
  if cont {
    vm.rstack[rp - 1] = idx
    (sp - 1, rp, vm.code[pc + 1])
  } else {
    (sp - 1, rp - 2, pc + 2)
  }
}

fn w_leave(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  (sp, rp - 2, vm.code[pc + 1])
}

fn w_i(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp] = vm.rstack[rp - 1]
  (sp + 1, rp, pc + 1)
}

fn w_j(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp] = vm.rstack[rp - 3]
  (sp + 1, rp, pc + 1)
}

fn w_dot(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.mix_out(vm.dstack[sp - 1])
  (sp - 1, rp, pc + 1)
}

fn w_depth(vm : ForthVm, sp : Int, rp : Int, pc : Int) -> (Int, Int, Int) {
  vm.dstack[sp] = sp
  (sp + 1, rp, pc + 1)
}

pub fn install_core_words(vm : ForthVm) -> CoreTokens {
  let lit = vm.register_prim("(LIT)", w_lit)
  let branch = vm.register_prim("(BRANCH)", w_branch)
  let zbranch = vm.register_prim("(0BRANCH)", w_zbranch)
  let exit_tok = vm.register_prim("EXIT", w_exit)
  let halt_tok = vm.register_prim("HALT", w_halt)
  let do_tok = vm.register_prim("(DO)", w_do)
  let loop_tok = vm.register_prim("(LOOP)", w_loop)
  let plus_loop_tok = vm.register_prim("(+LOOP)", w_plus_loop)
  let leave_tok = vm.register_prim("(LEAVE)", w_leave)

  let _ = vm.register_prim("DUP", w_dup)
  let _ = vm.register_prim("DROP", w_drop)
  let _ = vm.register_prim("SWAP", w_swap)
  let _ = vm.register_prim("OVER", w_over)
  let _ = vm.register_prim("ROT", w_rot)
  let _ = vm.register_prim("-ROT", w_nrot)
  let _ = vm.register_prim("NIP", w_nip)
  let _ = vm.register_prim("TUCK", w_tuck)
  let _ = vm.register_prim("2DUP", w_2dup)
  let _ = vm.register_prim("2DROP", w_2drop)
  let _ = vm.register_prim("PICK", w_pick)

  let _ = vm.register_prim(">R", w_to_r)
  let _ = vm.register_prim("R>", w_from_r)
  let _ = vm.register_prim("R@", w_r_fetch)

  let _ = vm.register_prim("+", w_add)
  let _ = vm.register_prim("-", w_sub)
  let _ = vm.register_prim("*", w_mul)
  let _ = vm.register_prim("/", w_div)
  let _ = vm.register_prim("MOD", w_mod)
  let _ = vm.register_prim("/MOD", w_divmod)
  let _ = vm.register_prim("NEGATE", w_negate)
  let _ = vm.register_prim("ABS", w_abs)
  let _ = vm.register_prim("1+", w_1plus)
  let _ = vm.register_prim("1-", w_1minus)
  let _ = vm.register_prim("2*", w_2mul)
  let _ = vm.register_prim("2/", w_2div)
  let _ = vm.register_prim("LSHIFT", w_lshift)
  let _ = vm.register_prim("RSHIFT", w_rshift)
  let _ = vm.register_prim("AND", w_and)
  let _ = vm.register_prim("OR", w_or)
  let _ = vm.register_prim("XOR", w_xor)
  let _ = vm.register_prim("INVERT", w_invert)
  let _ = vm.register_prim("MIN", w_min)
  let _ = vm.register_prim("MAX", w_max)

  let _ = vm.register_prim("=", w_eq)
  let _ = vm.register_prim("<>", w_neq)
  let _ = vm.register_prim("<", w_lt)
  let _ = vm.register_prim(">", w_gt)
  let _ = vm.register_prim("0=", w_zeq)
  let _ = vm.register_prim("0<", w_zlt)
  let _ = vm.register_prim("0>", w_zgt)

  let _ = vm.register_prim("@", w_fetch)
  let _ = vm.register_prim("!", w_store)
  let _ = vm.register_prim("+!", w_plus_store)
  let _ = vm.register_prim("C@", w_cfetch)
  let _ = vm.register_prim("C!", w_cstore)
  let _ = vm.register_prim("SEXT8", w_sext8)

  let _ = vm.register_prim("I", w_i)
  let _ = vm.register_prim("J", w_j)
  let _ = vm.register_prim(".", w_dot)
  let _ = vm.register_prim("EMIT", w_dot)
  let _ = vm.register_prim("DEPTH", w_depth)

  {
    lit,
    branch,
    zbranch,
    exit_tok,
    halt_tok,
    do_tok,
    loop_tok,
    plus_loop_tok,
    leave_tok,
  }
}
