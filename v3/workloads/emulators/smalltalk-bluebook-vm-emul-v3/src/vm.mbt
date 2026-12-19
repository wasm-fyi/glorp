/// Smalltalk-80 BlueBook bytecode interpreter with WasmGC native exception
/// unwinding (`suberror NonLocalReturn`) for `^expr` inside block closures,
/// polymorphic inline caches, `super` sends, and `doesNotUnderstand:` dispatch.

pub suberror NonLocalReturn {
  NonLocalReturn(Int, StOop)
}

pub struct StVm {
  cls_object : StClass
  cls_nil : StClass
  cls_true : StClass
  cls_false : StClass
  cls_small_int : StClass
  cls_array : StClass
  cls_string : StClass
  cls_block : StClass
  cls_message : StClass
  classes : Map[String, StClass]
  pic : PicTable
  mut next_fid : Int
  mut instr_count : Int64
  mut sends_count : Int64
  mut super_sends_count : Int
  mut closures_created : Int
  mut closures_invoked : Int
  mut non_local_returns : Int
  mut objects_allocated : Int
  mut primitives_executed : Int64
}

pub fn StVm::new(
  cls_object : StClass,
  cls_nil : StClass,
  cls_true : StClass,
  cls_false : StClass,
  cls_small_int : StClass,
  cls_array : StClass,
  cls_string : StClass,
  cls_block : StClass,
  cls_message : StClass,
  classes : Map[String, StClass],
  pic : PicTable,
) -> StVm {
  {
    cls_object,
    cls_nil,
    cls_true,
    cls_false,
    cls_small_int,
    cls_array,
    cls_string,
    cls_block,
    cls_message,
    classes,
    pic,
    next_fid: 1,
    instr_count: 0L,
    sends_count: 0L,
    super_sends_count: 0,
    closures_created: 0,
    closures_invoked: 0,
    non_local_returns: 0,
    objects_allocated: 0,
    primitives_executed: 0L,
  }
}

pub fn StVm::class_of(self : StVm, oop : StOop) -> StClass {
  match oop {
    SmallInt(_) => self.cls_small_int
    StBool(true) => self.cls_true
    StBool(false) => self.cls_false
    StNil => self.cls_nil
    StObj(cls, _) => cls
    StArray(_) => self.cls_array
    StString(_) => self.cls_string
    StBlock(_) => self.cls_block
  }
}

fn pop_oop(stack : Array[StOop]) -> StOop {
  match stack.pop() {
    Some(v) => v
    None => abort("Smalltalk operand stack underflow")
  }
}

fn peek_oop(stack : Array[StOop]) -> StOop {
  let len = stack.length()
  if len == 0 {
    abort("Smalltalk operand stack empty")
  }
  stack[len - 1]
}

fn is_falsy(oop : StOop) -> Bool {
  match oop {
    StBool(false) => true
    StNil => true
    _ => false
  }
}

fn StVm::exec_primitive(
  self : StVm,
  prim : Int,
  recv : StOop,
  args : Array[StOop],
) -> StOop? raise NonLocalReturn {
  match prim {
    1 => {
      // SmallInteger>>+
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(SmallInt(a + b))
        }
        _ => None
      }
    }
    2 => {
      // SmallInteger>>-
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(SmallInt(a - b))
        }
        _ => None
      }
    }
    3 => {
      // SmallInteger>>*
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(SmallInt(a * b))
        }
        _ => None
      }
    }
    4 => {
      // SmallInteger>>/
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          if b == 0L {
            None
          } else {
            self.primitives_executed = self.primitives_executed + 1L
            Some(SmallInt(a / b))
          }
        }
        _ => None
      }
    }
    5 => {
      // SmallInteger>><
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(StBool(a < b))
        }
        _ => None
      }
    }
    6 => {
      // SmallInteger>>>
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(StBool(a > b))
        }
        _ => None
      }
    }
    7 => {
      // SmallInteger>>=
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(StBool(a == b))
        }
        _ => Some(StBool(false))
      }
    }
    8 => {
      // SmallInteger>>\\ (modulo)
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          if b == 0L {
            None
          } else {
            self.primitives_executed = self.primitives_executed + 1L
            Some(SmallInt(a % b))
          }
        }
        _ => None
      }
    }
    9 => {
      // SmallInteger>><=
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(StBool(a <= b))
        }
        _ => None
      }
    }
    10 => {
      // SmallInteger>>>=
      match (recv, args[0]) {
        (SmallInt(a), SmallInt(b)) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(StBool(a >= b))
        }
        _ => None
      }
    }
    20 => {
      // Array>>at: (1-based indexing per Smalltalk-80 BlueBook)
      match (recv, args[0]) {
        (StArray(arr), SmallInt(idx)) => {
          let i = idx.to_int() - 1
          if i >= 0 && i < arr.length() {
            self.primitives_executed = self.primitives_executed + 1L
            Some(arr[i])
          } else {
            None
          }
        }
        _ => None
      }
    }
    21 => {
      // Array>>at:put: (1-based indexing, returns stored value)
      match (recv, args[0]) {
        (StArray(arr), SmallInt(idx)) => {
          let i = idx.to_int() - 1
          if i >= 0 && i < arr.length() {
            arr[i] = args[1]
            self.primitives_executed = self.primitives_executed + 1L
            Some(args[1])
          } else {
            None
          }
        }
        _ => None
      }
    }
    22 => {
      // Array>>size
      match recv {
        StArray(arr) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(SmallInt(arr.length().to_int64()))
        }
        _ => None
      }
    }
    23 => {
      // Array>>newSize: (allocate fresh StArray of given size filled with nil)
      match args[0] {
        SmallInt(n) => {
          let sz = n.to_int()
          if sz >= 0 {
            self.primitives_executed = self.primitives_executed + 1L
            self.objects_allocated = self.objects_allocated + 1
            Some(StArray(Array::make(sz, StNil)))
          } else {
            None
          }
        }
        _ => None
      }
    }
    30 => {
      // BlockContext>>value
      match recv {
        StBlock(blk) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(self.invoke_block(blk, []))
        }
        _ => None
      }
    }
    31 => {
      // BlockContext>>value:
      match recv {
        StBlock(blk) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(self.invoke_block(blk, [args[0]]))
        }
        _ => None
      }
    }
    32 => {
      // BlockContext>>value:value:
      match recv {
        StBlock(blk) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(self.invoke_block(blk, [args[0], args[1]]))
        }
        _ => None
      }
    }
    33 => {
      // BlockContext>>whileTrue:
      match (recv, args[0]) {
        (StBlock(cond_blk), StBlock(body_blk)) => {
          self.primitives_executed = self.primitives_executed + 1L
          while true {
            let cond_val = self.invoke_block(cond_blk, [])
            match cond_val {
              StBool(true) => {
                let _ = self.invoke_block(body_blk, [])
              }
              _ => break
            }
          }
          Some(StNil)
        }
        _ => None
      }
    }
    42 => {
      // String>>size
      match recv {
        StString(s) => {
          self.primitives_executed = self.primitives_executed + 1L
          Some(SmallInt(s.length().to_int64()))
        }
        _ => None
      }
    }
    50 => {
      // Object>>basicNew (allocates a fresh instance of receiver's class)
      let cls = self.class_of(recv)
      self.primitives_executed = self.primitives_executed + 1L
      self.objects_allocated = self.objects_allocated + 1
      Some(cls.new_instance())
    }
    _ => None
  }
}

fn StVm::dispatch_dnu(
  self : StVm,
  recv : StOop,
  recv_cls : StClass,
  selector : String,
  args : Array[StOop],
) -> StOop raise NonLocalReturn {
  self.objects_allocated = self.objects_allocated + 1
  let msg = StObj(self.cls_message, [StString(selector), StArray(args)])
  match recv_cls.lookup_method("doesNotUnderstand:") {
    Some((dnu_meth, dnu_cls)) => self.exec_method(recv, dnu_meth, dnu_cls, [msg])
    None => abort("missing Object>>doesNotUnderstand:")
  }
}

fn StVm::send_message(
  self : StVm,
  recv : StOop,
  selector : String,
  args : Array[StOop],
  pic_slot : Int,
) -> StOop raise NonLocalReturn {
  let recv_cls = self.class_of(recv)
  match self.pic.lookup(pic_slot, recv_cls, selector) {
    Some((meth, def_cls)) => self.exec_method(recv, meth, def_cls, args)
    None => self.dispatch_dnu(recv, recv_cls, selector, args)
  }
}

fn StVm::send_super(
  self : StVm,
  recv : StOop,
  home_class : StClass,
  selector : String,
  args : Array[StOop],
) -> StOop raise NonLocalReturn {
  match home_class.lookup_super(selector) {
    Some((meth, def_cls)) => self.exec_method(recv, meth, def_cls, args)
    None => {
      self.pic.dnu_count = self.pic.dnu_count + 1
      let recv_cls = self.class_of(recv)
      self.dispatch_dnu(recv, recv_cls, selector, args)
    }
  }
}

pub fn StVm::exec_method(
  self : StVm,
  recv : StOop,
  meth : CompiledMethod,
  def_cls : StClass,
  args : Array[StOop],
) -> StOop raise NonLocalReturn {
  if meth.primitive > 0 {
    match self.exec_primitive(meth.primitive, recv, args) {
      Some(res) => return res
      None => ()
    }
  }

  let frame_id = self.next_fid
  self.next_fid = self.next_fid + 1

  let env = LexicalEnv::new(meth.num_temps, None)
  for i = 0; i < args.length(); i = i + 1 {
    env.slots[i] = args[i]
  }

  try {
    self.run_frame(
      frame_id,
      false,
      recv,
      def_cls,
      meth,
      env,
      0,
    )
  } catch {
    NonLocalReturn(target_id, val) => {
      if target_id == frame_id {
        self.non_local_returns = self.non_local_returns + 1
        val
      } else {
        raise NonLocalReturn(target_id, val)
      }
    }
  }
}

pub fn StVm::invoke_block(
  self : StVm,
  blk : BlockContext,
  args : Array[StOop],
) -> StOop raise NonLocalReturn {
  self.closures_invoked = self.closures_invoked + 1
  let total_slots = blk.argc + blk.num_locals
  let env = LexicalEnv::new(total_slots, Some(blk.captured_env))
  let n = if args.length() < blk.argc { args.length() } else { blk.argc }
  for i = 0; i < n; i = i + 1 {
    env.slots[i] = args[i]
  }
  self.run_frame(
    blk.home_id,
    true,
    blk.home_receiver,
    blk.home_class,
    blk.method_ref,
    env,
    blk.start_pc,
  )
}

fn StVm::run_frame(
  self : StVm,
  home_id : Int,
  is_block : Bool,
  recv : StOop,
  home_class : StClass,
  meth : CompiledMethod,
  env : LexicalEnv,
  start_pc : Int,
) -> StOop raise NonLocalReturn {
  let code = meth.code
  let literals = meth.literals
  let stack : Array[StOop] = []
  let mut pc = start_pc

  while true {
    self.instr_count = self.instr_count + 1L
    match code[pc] {
      PushReceiver => {
        stack.push(recv)
        pc = pc + 1
      }
      PushTemp(depth, idx) => {
        stack.push(env.get(depth, idx))
        pc = pc + 1
      }
      StoreTemp(depth, idx) => {
        env.set(depth, idx, peek_oop(stack))
        pc = pc + 1
      }
      PushInstVar(idx) => {
        match recv {
          StObj(_, fields) => stack.push(fields[idx])
          _ => stack.push(StNil)
        }
        pc = pc + 1
      }
      StoreInstVar(idx) => {
        let v = peek_oop(stack)
        match recv {
          StObj(_, fields) => fields[idx] = v
          _ => ()
        }
        pc = pc + 1
      }
      PushLiteral(idx) => {
        stack.push(literals[idx])
        pc = pc + 1
      }
      PushSmallInt(n) => {
        stack.push(SmallInt(n))
        pc = pc + 1
      }
      PushBool(b) => {
        stack.push(StBool(b))
        pc = pc + 1
      }
      PushNil => {
        stack.push(StNil)
        pc = pc + 1
      }
      Pop => {
        let _ = pop_oop(stack)
        pc = pc + 1
      }
      Dup => {
        stack.push(peek_oop(stack))
        pc = pc + 1
      }
      Jump(target) => pc = target
      JumpIfFalse(target) => {
        let cond = pop_oop(stack)
        if is_falsy(cond) {
          pc = target
        } else {
          pc = pc + 1
        }
      }
      BlockCopy(argc, num_locals, end_pc) => {
        let blk : BlockContext = {
          home_id,
          home_receiver: recv,
          home_class,
          method_ref: meth,
          captured_env: env,
          start_pc: pc + 1,
          argc,
          num_locals,
        }
        self.closures_created = self.closures_created + 1
        self.objects_allocated = self.objects_allocated + 1
        stack.push(StBlock(blk))
        pc = end_pc
      }
      Send(selector, argc, pic_slot) => {
        let args : Array[StOop] = Array::make(argc, StNil)
        let mut i = argc - 1
        while i >= 0 {
          args[i] = pop_oop(stack)
          i = i - 1
        }
        let msg_recv = pop_oop(stack)
        self.sends_count = self.sends_count + 1L
        let res = self.send_message(msg_recv, selector, args, pic_slot)
        stack.push(res)
        pc = pc + 1
      }
      SuperSend(selector, argc, _pic_slot) => {
        let args : Array[StOop] = Array::make(argc, StNil)
        let mut i = argc - 1
        while i >= 0 {
          args[i] = pop_oop(stack)
          i = i - 1
        }
        let msg_recv = pop_oop(stack)
        self.sends_count = self.sends_count + 1L
        self.super_sends_count = self.super_sends_count + 1
        let res = self.send_super(msg_recv, home_class, selector, args)
        stack.push(res)
        pc = pc + 1
      }
      ReturnTop => return pop_oop(stack)
      BlockReturn => {
        let val = pop_oop(stack)
        if is_block {
          raise NonLocalReturn(home_id, val)
        } else {
          return val
        }
      }
    }
  }
  StNil
}
