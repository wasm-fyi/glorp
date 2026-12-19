/// MIT CADR Microcode Engine: A-Memory, M-Memory, PDL Stack,
/// CDR-Coded Memory Space, and Baker Incremental Read-Barrier / Scavenger.

pub struct CadrMachine {
  a_mem : Array[Int64]       // 1024-entry A-Memory scratchpad
  m_mem : Array[LispVal]     // 64-entry M-Memory fast tagged registers
  pdl : Array[LispVal]       // Push-Down List hardware operand/call stack
  cells : Array[CdrCell]     // Linear CDR-coded heap (for CdrNext + Baker copy)
  gray_queue : Array[Int]
  obarray : Array[(String, LispVal)]
  mut micro_ops : Int64
  mut cdr_next_hops : Int
  mut cdr_nil_hits : Int
  mut cdr_normal_hops : Int
  mut baker_evacuations : Int
  mut baker_barriers : Int
  mut traps_caught : Int
}

pub fn CadrMachine::new() -> CadrMachine {
  {
    a_mem: Array::make(1024, 0L),
    m_mem: Array::make(64, Nil),
    pdl: [],
    cells: [],
    gray_queue: [],
    obarray: [],
    micro_ops: 0L,
    cdr_next_hops: 0,
    cdr_nil_hits: 0,
    cdr_normal_hops: 0,
    baker_evacuations: 0,
    baker_barriers: 0,
    traps_caught: 0,
  }
}

pub fn CadrMachine::alloc_cell(
  self : CadrMachine,
  car : LispVal,
  cdr_code : CdrCode,
  cdr_ref : LispVal,
) -> CdrCell {
  let id = self.cells.length()
  let cell : CdrCell = {
    id,
    car,
    cdr_code,
    cdr_ref,
    next_id: id + 1,
    color: ToSpace,
    forwarded_to: -1,
  }
  self.cells.push(cell)
  cell
}

/// Allocate a contiguous CDR-coded list in linear memory:
/// elements 0..len-2 get CdrNext, element len-1 gets CdrNil!
pub fn CadrMachine::alloc_cdr_coded_list(
  self : CadrMachine,
  items : Array[LispVal],
) -> LispVal {
  let n = items.length()
  if n == 0 {
    return Nil
  }
  let base_id = self.cells.length()
  for i = 0; i < n; i = i + 1 {
    let code = if i + 1 == n { CdrNil } else { CdrNext }
    let _ = self.alloc_cell(items[i], code, Nil)
  }
  Cons(self.cells[base_id])
}

/// Baker-style incremental read-barrier: if a cell was marked FromSpace,
/// evacuate it to a fresh ToSpace cell and install a forwarding pointer.
pub fn CadrMachine::baker_read_barrier(
  self : CadrMachine,
  v : LispVal,
) -> LispVal {
  self.baker_barriers += 1
  match v {
    Evacuated(target_id) => Cons(self.cells[target_id])
    Cons(c) => {
      if c.forwarded_to >= 0 {
        return Cons(self.cells[c.forwarded_to])
      }
      match c.color {
        FromSpace => {
          let new_cell = self.alloc_cell(c.car, c.cdr_code, c.cdr_ref)
          new_cell.next_id = c.next_id
          new_cell.color = Gray
          c.forwarded_to = new_cell.id
          c.car = Evacuated(new_cell.id)
          c.cdr_code = CdrError
          self.gray_queue.push(new_cell.id)
          self.baker_evacuations += 1
          Cons(new_cell)
        }
        _ => v
      }
    }
    _ => v
  }
}

/// Flip a range of live cells to FromSpace and run incremental gray-queue scavenge steps.
pub fn CadrMachine::baker_flip_and_scavenge(
  self : CadrMachine,
  start_idx : Int,
  end_idx : Int,
  budget : Int,
) -> Unit {
  let lim = if end_idx < self.cells.length() {
    end_idx
  } else {
    self.cells.length()
  }
  for i = start_idx; i < lim; i = i + 1 {
    let c = self.cells[i]
    if c.forwarded_to < 0 {
      c.color = FromSpace
    }
  }
  // Evacuate roots in M-Memory
  for m = 0; m < 16; m = m + 1 {
    self.m_mem[m] = self.baker_read_barrier(self.m_mem[m])
  }
  // Incremental scavenge up to budget gray cells
  let mut done = 0
  while done < budget && self.gray_queue.length() > 0 {
    let gid = self.gray_queue.pop().unwrap()
    let gc = self.cells[gid]
    gc.car = self.baker_read_barrier(gc.car)
    gc.cdr_ref = self.baker_read_barrier(gc.cdr_ref)
    gc.color = ToSpace
    done += 1
  }
}

/// Microcoded CAR with read-barrier & type-dispatch trap.
pub fn CadrMachine::car(self : CadrMachine, v : LispVal) -> LispVal raise CadrTrap {
  self.micro_ops += 1L
  let resolved = self.baker_read_barrier(v)
  match resolved {
    Nil => Nil
    Cons(c) => self.baker_read_barrier(c.car)
    _ => raise TypeMismatch("CAR on non-list")
  }
}

/// Microcoded CDR decoding CdrNext / CdrNil / CdrNormal / CdrError.
pub fn CadrMachine::cdr(self : CadrMachine, v : LispVal) -> LispVal raise CadrTrap {
  self.micro_ops += 1L
  let resolved = self.baker_read_barrier(v)
  match resolved {
    Nil => Nil
    Cons(c) =>
      match c.cdr_code {
        CdrNext => {
          self.cdr_next_hops += 1
          if c.next_id >= 0 && c.next_id < self.cells.length() {
            self.baker_read_barrier(Cons(self.cells[c.next_id]))
          } else {
            Nil
          }
        }
        CdrNil => {
          self.cdr_nil_hits += 1
          Nil
        }
        CdrNormal => {
          self.cdr_normal_hops += 1
          self.baker_read_barrier(c.cdr_ref)
        }
        CdrError => raise CdrErrorTrap(c.id)
      }
    _ => raise TypeMismatch("CDR on non-list")
  }
}

/// Microcoded RPLACD: mutating a CdrNext cell converts it in-place to CdrNormal!
pub fn CadrMachine::rplacd(
  self : CadrMachine,
  cell_val : LispVal,
  new_cdr : LispVal,
) -> Unit raise CadrTrap {
  self.micro_ops += 1L
  let resolved = self.baker_read_barrier(cell_val)
  let c = resolved.as_cons()
  c.cdr_code = CdrNormal
  c.cdr_ref = new_cdr
}

pub fn CadrMachine::push_pdl(self : CadrMachine, v : LispVal) -> Unit {
  self.micro_ops += 1L
  self.pdl.push(v)
}

pub fn CadrMachine::pop_pdl(self : CadrMachine) -> LispVal raise CadrTrap {
  self.micro_ops += 1L
  match self.pdl.pop() {
    Some(v) => v
    None => raise StackUnderflow
  }
}

pub fn CadrMachine::intern(self : CadrMachine, name : String, val : LispVal) -> LispVal {
  for i = 0; i < self.obarray.length(); i = i + 1 {
    if self.obarray[i].0 == name {
      self.obarray[i] = (name, val)
      return Symbol(name, i)
    }
  }
  let idx = self.obarray.length()
  self.obarray.push((name, val))
  Symbol(name, idx)
}

pub fn CadrMachine::lookup_sym(self : CadrMachine, name : String) -> LispVal raise CadrTrap {
  for i = 0; i < self.obarray.length(); i = i + 1 {
    if self.obarray[i].0 == name {
      return self.obarray[i].1
    }
  }
  raise UnboundSymbol(name)
}
