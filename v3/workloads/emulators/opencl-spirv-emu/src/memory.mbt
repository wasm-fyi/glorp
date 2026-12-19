/// Isolated SPIR-V multi-memory spaces (Global, Uniform, Workgroup, Function, Input)
/// with strict bounds checking and native Wasm3 exception traps (`suberror SpirvTrap`).

pub suberror SpirvTrap {
  OutOfBounds(String)
  InvalidPointer(String)
  ReadOnlyMemory(String)
  BarrierDivergence(String)
  DecodeError(String)
  InvalidOpcode(Int)
  MissingSsaValue(Int)
  TypeMismatch(String)
  DivisionByZero
  UnreachableExecuted
}

pub const SC_UNIFORM_CONSTANT : Int = 0
pub const SC_INPUT : Int = 1
pub const SC_UNIFORM : Int = 2
pub const SC_OUTPUT : Int = 3
pub const SC_WORKGROUP : Int = 4
pub const SC_CROSS_WORKGROUP : Int = 5
pub const SC_PRIVATE : Int = 6
pub const SC_FUNCTION : Int = 7
pub const SC_STORAGE_BUFFER : Int = 12

pub const BUILTIN_NUM_WORKGROUPS : Int = 24
pub const BUILTIN_WORKGROUP_SIZE : Int = 25
pub const BUILTIN_WORKGROUP_ID : Int = 26
pub const BUILTIN_LOCAL_INVOCATION_ID : Int = 27
pub const BUILTIN_GLOBAL_INVOCATION_ID : Int = 28
pub const BUILTIN_LOCAL_INVOCATION_INDEX : Int = 29

pub struct SpirvPtr {
  storage_class : Int
  slab_id : Int
  word_offset : Int
  pointee_type : Int
}

pub fn SpirvPtr::new(
  storage_class : Int,
  slab_id : Int,
  word_offset : Int,
  pointee_type : Int,
) -> SpirvPtr {
  { storage_class, slab_id, word_offset, pointee_type }
}

pub fn SpirvPtr::offset(
  self : SpirvPtr,
  delta_words : Int,
  new_pointee_type : Int,
) -> SpirvPtr {
  {
    storage_class: self.storage_class,
    slab_id: self.slab_id,
    word_offset: self.word_offset + delta_words,
    pointee_type: new_pointee_type,
  }
}

pub struct MemorySlab {
  words : Array[Int]
  read_only : Bool
  name : String
}

pub fn MemorySlab::new(
  size_words : Int,
  read_only : Bool,
  name : String,
) -> MemorySlab {
  { words: Array::make(size_words, 0), read_only, name }
}

pub fn MemorySlab::from_words(
  words : Array[Int],
  read_only : Bool,
  name : String,
) -> MemorySlab {
  { words, read_only, name }
}

pub struct MemoryContext {
  global_slabs : Map[Int, MemorySlab]
  uniform_slabs : Map[Int, MemorySlab]
  workgroup_slabs : Map[Int, MemorySlab]
  var_to_binding : Map[Int, Int]
}

pub fn MemoryContext::new() -> MemoryContext {
  {
    global_slabs: {},
    uniform_slabs: {},
    workgroup_slabs: {},
    var_to_binding: {},
  }
}

pub fn MemoryContext::bind_global(
  self : MemoryContext,
  binding : Int,
  slab : MemorySlab,
) -> Unit {
  self.global_slabs.set(binding, slab)
}

pub fn MemoryContext::bind_uniform(
  self : MemoryContext,
  binding : Int,
  slab : MemorySlab,
) -> Unit {
  self.uniform_slabs.set(binding, slab)
}

pub fn MemoryContext::map_var_binding(
  self : MemoryContext,
  var_id : Int,
  binding : Int,
) -> Unit {
  self.var_to_binding.set(var_id, binding)
}

pub fn MemoryContext::clear_workgroup(self : MemoryContext) -> Unit {
  self.workgroup_slabs.clear()
}

pub fn MemoryContext::alloc_workgroup_slab(
  self : MemoryContext,
  var_id : Int,
  word_count : Int,
  name : String,
) -> Unit {
  self.workgroup_slabs.set(var_id, MemorySlab::new(word_count, false, name))
}

fn MemoryContext::resolve_slab(
  self : MemoryContext,
  ptr : SpirvPtr,
  func_slabs : Map[Int, MemorySlab],
  input_slabs : Map[Int, MemorySlab],
) -> MemorySlab raise SpirvTrap {
  let sc = ptr.storage_class
  if sc == SC_STORAGE_BUFFER ||
    sc == SC_CROSS_WORKGROUP ||
    sc == SC_UNIFORM_CONSTANT {
    let key = match self.var_to_binding.get(ptr.slab_id) {
      Some(b) => b
      None => ptr.slab_id
    }
    match self.global_slabs.get(key) {
      Some(s) => s
      None => raise InvalidPointer("missing global slab for id=" + ptr.slab_id.to_string())
    }
  } else if sc == SC_UNIFORM {
    let key = match self.var_to_binding.get(ptr.slab_id) {
      Some(b) => b
      None => ptr.slab_id
    }
    match self.uniform_slabs.get(key) {
      Some(s) => s
      None => raise InvalidPointer("missing uniform slab for id=" + ptr.slab_id.to_string())
    }
  } else if sc == SC_WORKGROUP {
    match self.workgroup_slabs.get(ptr.slab_id) {
      Some(s) => s
      None => raise InvalidPointer("missing workgroup slab for var=" + ptr.slab_id.to_string())
    }
  } else if sc == SC_FUNCTION || sc == SC_PRIVATE {
    match func_slabs.get(ptr.slab_id) {
      Some(s) => s
      None => raise InvalidPointer("missing function slab for var=" + ptr.slab_id.to_string())
    }
  } else if sc == SC_INPUT {
    match input_slabs.get(ptr.slab_id) {
      Some(s) => s
      None => raise InvalidPointer("missing input slab for var=" + ptr.slab_id.to_string())
    }
  } else {
    raise InvalidPointer("unsupported storage class=" + sc.to_string())
  }
}

pub fn MemoryContext::load_word(
  self : MemoryContext,
  ptr : SpirvPtr,
  func_slabs : Map[Int, MemorySlab],
  input_slabs : Map[Int, MemorySlab],
) -> Int raise SpirvTrap {
  let slab = self.resolve_slab(ptr, func_slabs, input_slabs)
  if ptr.word_offset < 0 || ptr.word_offset >= slab.words.length() {
    raise OutOfBounds(
      "load out of bounds in " +
      slab.name +
      " offset=" +
      ptr.word_offset.to_string() +
      " len=" +
      slab.words.length().to_string(),
    )
  }
  slab.words[ptr.word_offset]
}

pub fn MemoryContext::store_word(
  self : MemoryContext,
  ptr : SpirvPtr,
  val : Int,
  func_slabs : Map[Int, MemorySlab],
  input_slabs : Map[Int, MemorySlab],
) -> Unit raise SpirvTrap {
  let slab = self.resolve_slab(ptr, func_slabs, input_slabs)
  if slab.read_only {
    raise ReadOnlyMemory("cannot store to read-only slab " + slab.name)
  }
  if ptr.word_offset < 0 || ptr.word_offset >= slab.words.length() {
    raise OutOfBounds(
      "store out of bounds in " +
      slab.name +
      " offset=" +
      ptr.word_offset.to_string() +
      " len=" +
      slab.words.length().to_string(),
    )
  }
  slab.words[ptr.word_offset] = val
}

pub fn MemoryContext::atomic_iadd(
  self : MemoryContext,
  ptr : SpirvPtr,
  delta : Int,
  func_slabs : Map[Int, MemorySlab],
  input_slabs : Map[Int, MemorySlab],
) -> Int raise SpirvTrap {
  let slab = self.resolve_slab(ptr, func_slabs, input_slabs)
  if slab.read_only {
    raise ReadOnlyMemory("cannot atomic-add read-only slab " + slab.name)
  }
  if ptr.word_offset < 0 || ptr.word_offset >= slab.words.length() {
    raise OutOfBounds(
      "atomic_iadd out of bounds in " +
      slab.name +
      " offset=" +
      ptr.word_offset.to_string(),
    )
  }
  let old = slab.words[ptr.word_offset]
  slab.words[ptr.word_offset] = old + delta
  old
}

pub fn MemoryContext::atomic_exchange(
  self : MemoryContext,
  ptr : SpirvPtr,
  val : Int,
  func_slabs : Map[Int, MemorySlab],
  input_slabs : Map[Int, MemorySlab],
) -> Int raise SpirvTrap {
  let slab = self.resolve_slab(ptr, func_slabs, input_slabs)
  if slab.read_only {
    raise ReadOnlyMemory("cannot atomic-exchange read-only slab " + slab.name)
  }
  if ptr.word_offset < 0 || ptr.word_offset >= slab.words.length() {
    raise OutOfBounds("atomic_exchange out of bounds in " + slab.name)
  }
  let old = slab.words[ptr.word_offset]
  slab.words[ptr.word_offset] = val
  old
}

pub fn MemoryContext::atomic_umin(
  self : MemoryContext,
  ptr : SpirvPtr,
  val : Int,
  func_slabs : Map[Int, MemorySlab],
  input_slabs : Map[Int, MemorySlab],
) -> Int raise SpirvTrap {
  let slab = self.resolve_slab(ptr, func_slabs, input_slabs)
  if slab.read_only {
    raise ReadOnlyMemory("cannot atomic-umin read-only slab " + slab.name)
  }
  if ptr.word_offset < 0 || ptr.word_offset >= slab.words.length() {
    raise OutOfBounds("atomic_umin out of bounds in " + slab.name)
  }
  let old = slab.words[ptr.word_offset]
  if val.reinterpret_as_uint() < old.reinterpret_as_uint() {
    slab.words[ptr.word_offset] = val
  }
  old
}

pub fn MemoryContext::atomic_umax(
  self : MemoryContext,
  ptr : SpirvPtr,
  val : Int,
  func_slabs : Map[Int, MemorySlab],
  input_slabs : Map[Int, MemorySlab],
) -> Int raise SpirvTrap {
  let slab = self.resolve_slab(ptr, func_slabs, input_slabs)
  if slab.read_only {
    raise ReadOnlyMemory("cannot atomic-umax read-only slab " + slab.name)
  }
  if ptr.word_offset < 0 || ptr.word_offset >= slab.words.length() {
    raise OutOfBounds("atomic_umax out of bounds in " + slab.name)
  }
  let old = slab.words[ptr.word_offset]
  if val.reinterpret_as_uint() > old.reinterpret_as_uint() {
    slab.words[ptr.word_offset] = val
  }
  old
}
