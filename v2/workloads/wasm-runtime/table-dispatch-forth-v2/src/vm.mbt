pub struct ForthVm {
  dstack : FixedArray[Int]
  rstack : FixedArray[Int]
  mem : FixedArray[Int]
  code : Array[Int]
  handlers : Array[(ForthVm, Int, Int, Int) -> (Int, Int, Int)]
  word_entry : Array[Int]
  dict : Map[String, Int]
  mut here : Int
  mut out_acc : UInt64
  mut emit_count : Int
  mut steps : Int
  mut halted : Bool
}

pub fn ForthVm::new() -> ForthVm {
  {
    dstack: FixedArray::make(1024, 0),
    rstack: FixedArray::make(512, 0),
    mem: FixedArray::make(4096, 0),
    code: [],
    handlers: [],
    word_entry: [],
    dict: {},
    here: 0,
    out_acc: 14695981039346656037UL,
    emit_count: 0,
    steps: 0,
    halted: false,
  }
}

pub fn ForthVm::mix_out(self : ForthVm, val : Int) -> Unit {
  let u = val.to_int64().reinterpret_as_uint64()
  self.out_acc = (self.out_acc ^ (u & 0xFFFFFFFFUL)) * 1099511628211UL
  self.out_acc = (self.out_acc ^ (u >> 16)) * 1099511628211UL
  self.emit_count = self.emit_count + 1
}

pub fn ForthVm::register_prim(
  self : ForthVm,
  name : String,
  handler : (ForthVm, Int, Int, Int) -> (Int, Int, Int),
) -> Int {
  let tok = self.handlers.length()
  self.handlers.push(handler)
  self.word_entry.push(-1)
  self.dict.set(name, tok)
  tok
}

pub fn ForthVm::register_colon(
  self : ForthVm,
  name : String,
  entry_pc : Int,
) -> Int {
  let tok = self.handlers.length()
  let target = entry_pc
  self.handlers.push(fn(vm, sp, rp, pc) {
    vm.rstack[rp] = pc + 1
    (sp, rp + 1, target)
  })
  self.word_entry.push(entry_pc)
  self.dict.set(name, tok)
  tok
}

pub fn ForthVm::register_const(self : ForthVm, name : String, value : Int) -> Int {
  let tok = self.handlers.length()
  let v = value
  self.handlers.push(fn(vm, sp, rp, pc) {
    vm.dstack[sp] = v
    (sp + 1, rp, pc + 1)
  })
  self.word_entry.push(-1)
  self.dict.set(name, tok)
  tok
}

pub fn ForthVm::run(
  self : ForthVm,
  start_pc : Int,
  max_steps : Int,
) -> (Int, Int, Int) {
  let mut sp = 0
  let mut rp = 0
  let mut pc = start_pc
  self.halted = false
  self.steps = 0
  let code_len = self.code.length()
  while !self.halted && self.steps < max_steps && pc >= 0 && pc < code_len {
    let tok = self.code[pc]
    let handler = self.handlers[tok]
    let (nsp, nrp, npc) = handler(self, sp, rp, pc)
    sp = nsp
    rp = nrp
    pc = npc
    self.steps = self.steps + 1
  }
  (sp, rp, pc)
}
