/// Smalltalk-80 image builder: constructs the class hierarchy, method
/// dictionaries, primitives, polymorphic shapes, visitor, accumulator, and
/// BenchmarkDriver bytecode program.

pub struct StImage {
  vm : StVm
  cls_driver : StClass
}

fn add_prim(
  cls : StClass,
  selector : String,
  argc : Int,
  prim : Int,
  pic : PicTable,
) -> Unit {
  let b = MethodBuilder::new(selector, cls.id, argc, argc, pic, primitive=prim)
  cls.add_method(selector, b.build())
}

fn add_m(
  cls : StClass,
  selector : String,
  argc : Int,
  num_temps : Int,
  pic : PicTable,
  build_fn : (MethodBuilder) -> Unit,
) -> Unit {
  let b = MethodBuilder::new(selector, cls.id, argc, num_temps, pic)
  build_fn(b)
  cls.add_method(selector, b.build())
}

pub fn build_smalltalk_image() -> StImage {
  let pic = PicTable::new()
  let classes : Map[String, StClass] = Map([])
  let mut next_cid = 1

  let reg = fn(name : String, sup : StClass?, ivars : Array[String]) -> StClass {
    let cid = next_cid
    next_cid = next_cid + 1
    let c = StClass::new(cid, name, sup, ivars)
    classes.set(name, c)
    c
  }

  // Core BlueBook class hierarchy
  let cls_object = reg("Object", None, [])
  let cls_nil = reg("UndefinedObject", Some(cls_object), [])
  let cls_boolean = reg("Boolean", Some(cls_object), [])
  let cls_true = reg("True", Some(cls_boolean), [])
  let cls_false = reg("False", Some(cls_boolean), [])
  let cls_magnitude = reg("Magnitude", Some(cls_object), [])
  let cls_small_int = reg("SmallInteger", Some(cls_magnitude), [])
  let cls_array = reg("Array", Some(cls_object), [])
  let cls_string = reg("String", Some(cls_object), [])
  let cls_block = reg("BlockContext", Some(cls_object), [])
  let cls_message = reg("Message", Some(cls_object), ["selector", "arguments"])

  // Domain hierarchy
  let cls_shape = reg("Shape", Some(cls_object), [])
  let cls_circle = reg("Circle", Some(cls_shape), ["radius"])
  let cls_colored_circle = reg("ColoredCircle", Some(cls_circle), ["color"])
  let cls_rectangle = reg("Rectangle", Some(cls_shape), ["width", "height"])
  let cls_triangle = reg(
    "Triangle",
    Some(cls_shape),
    ["base", "height", "sideA", "sideB"],
  )
  let cls_polygon = reg(
    "Polygon",
    Some(cls_shape),
    ["sides", "sideLen", "apothem"],
  )
  let cls_visitor = reg("AreaVisitor", Some(cls_object), ["total", "weighted"])
  let cls_accum = reg("Accumulator", Some(cls_object), ["sum", "count", "hash"])
  let cls_driver = reg(
    "BenchmarkDriver",
    Some(cls_object),
    ["shapes", "visitor", "accum"],
  )

  // ---- Object methods ----
  add_m(cls_object, "yourself", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })
  add_prim(cls_object, "basicNew", 0, 50, pic)
  add_m(cls_object, "isNil", 0, 0, pic, fn(b) {
    b.emit(PushBool(false))
    b.emit(ReturnTop)
  })
  add_m(cls_object, "describe", 0, 0, pic, fn(b) {
    b.emit(PushSmallInt(101L))
    b.emit(ReturnTop)
  })
  add_m(cls_object, "doesNotUnderstand:", 1, 1, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit_send("selector", 0)
    b.emit_send("size", 0)
    b.emit(PushSmallInt(1000L))
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })

  // ---- UndefinedObject ----
  add_m(cls_nil, "isNil", 0, 0, pic, fn(b) {
    b.emit(PushBool(true))
    b.emit(ReturnTop)
  })

  // ---- True / False (polymorphic boolean dispatch) ----
  add_m(cls_true, "ifTrue:ifFalse:", 2, 2, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit_send("value", 0)
    b.emit(ReturnTop)
  })
  add_m(cls_false, "ifTrue:ifFalse:", 2, 2, pic, fn(b) {
    b.emit(PushTemp(0, 1))
    b.emit_send("value", 0)
    b.emit(ReturnTop)
  })
  add_m(cls_true, "ifTrue:", 1, 1, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit_send("value", 0)
    b.emit(ReturnTop)
  })
  add_m(cls_false, "ifTrue:", 1, 1, pic, fn(b) {
    b.emit(PushNil)
    b.emit(ReturnTop)
  })
  add_m(cls_true, "not", 0, 0, pic, fn(b) {
    b.emit(PushBool(false))
    b.emit(ReturnTop)
  })
  add_m(cls_false, "not", 0, 0, pic, fn(b) {
    b.emit(PushBool(true))
    b.emit(ReturnTop)
  })

  // ---- Magnitude ----
  // between: min and: max
  add_m(cls_magnitude, "between:and:", 2, 2, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit(PushTemp(0, 0))
    b.emit_send(">=", 1)
    let j_false = b.emit_jump_if_false_placeholder()
    b.emit(PushReceiver)
    b.emit(PushTemp(0, 1))
    b.emit_send("<=", 1)
    b.emit(ReturnTop)
    b.patch_jump(j_false)
    b.emit(PushBool(false))
    b.emit(ReturnTop)
  })
  add_m(cls_magnitude, "min:", 1, 1, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit(PushTemp(0, 0))
    b.emit_send("<", 1)
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushReceiver)
      blk.emit(ReturnTop)
    })
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushTemp(1, 0))
      blk.emit(ReturnTop)
    })
    b.emit_send("ifTrue:ifFalse:", 2)
    b.emit(ReturnTop)
  })
  add_m(cls_magnitude, "max:", 1, 1, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit(PushTemp(0, 0))
    b.emit_send(">", 1)
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushReceiver)
      blk.emit(ReturnTop)
    })
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushTemp(1, 0))
      blk.emit(ReturnTop)
    })
    b.emit_send("ifTrue:ifFalse:", 2)
    b.emit(ReturnTop)
  })

  // ---- SmallInteger ----
  add_prim(cls_small_int, "+", 1, 1, pic)
  add_prim(cls_small_int, "-", 1, 2, pic)
  add_prim(cls_small_int, "*", 1, 3, pic)
  add_prim(cls_small_int, "/", 1, 4, pic)
  add_prim(cls_small_int, "<", 1, 5, pic)
  add_prim(cls_small_int, ">", 1, 6, pic)
  add_prim(cls_small_int, "=", 1, 7, pic)
  add_prim(cls_small_int, "\\\\", 1, 8, pic)
  add_prim(cls_small_int, "<=", 1, 9, pic)
  add_prim(cls_small_int, ">=", 1, 10, pic)

  add_m(cls_small_int, "abs", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit(PushSmallInt(0L))
    b.emit_send("<", 1)
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushSmallInt(0L))
      blk.emit(PushReceiver)
      blk.emit_send("-", 1)
      blk.emit(ReturnTop)
    })
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushReceiver)
      blk.emit(ReturnTop)
    })
    b.emit_send("ifTrue:ifFalse:", 2)
    b.emit(ReturnTop)
  })

  // timesRepeat: aBlock  (temps: [0]=aBlock, [1]=i)
  add_m(cls_small_int, "timesRepeat:", 1, 2, pic, fn(b) {
    b.emit(PushSmallInt(1L))
    b.emit(StoreTemp(0, 1))
    b.emit(Pop)
    b.emit_block(0, 0, fn(cond) {
      cond.emit(PushTemp(1, 1))
      cond.emit(PushReceiver)
      cond.emit_send("<=", 1)
      cond.emit(ReturnTop)
    })
    b.emit_block(0, 0, fn(body) {
      body.emit(PushTemp(1, 0))
      body.emit_send("value", 0)
      body.emit(Pop)
      body.emit(PushTemp(1, 1))
      body.emit(PushSmallInt(1L))
      body.emit_send("+", 1)
      body.emit(StoreTemp(1, 1))
      body.emit(ReturnTop)
    })
    b.emit_send("whileTrue:", 1)
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })

  add_m(cls_small_int, "describe", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit(PushSmallInt(7L))
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })

  // ---- BlockContext ----
  add_prim(cls_block, "value", 0, 30, pic)
  add_prim(cls_block, "value:", 1, 31, pic)
  add_prim(cls_block, "value:value:", 2, 32, pic)
  add_prim(cls_block, "whileTrue:", 1, 33, pic)

  // ---- String ----
  add_prim(cls_string, "size", 0, 42, pic)

  // ---- Message ----
  add_m(cls_message, "selector", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(ReturnTop)
  })
  add_m(cls_message, "arguments", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(1))
    b.emit(ReturnTop)
  })

  // ---- Array ----
  add_prim(cls_array, "at:", 1, 20, pic)
  add_prim(cls_array, "at:put:", 2, 21, pic)
  add_prim(cls_array, "size", 0, 22, pic)
  add_prim(cls_array, "newSize:", 1, 23, pic)

  // Array>>do: aBlock  (temps: [0]=aBlock, [1]=i, [2]=n)
  add_m(cls_array, "do:", 1, 3, pic, fn(b) {
    b.emit(PushSmallInt(1L))
    b.emit(StoreTemp(0, 1))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit_send("size", 0)
    b.emit(StoreTemp(0, 2))
    b.emit(Pop)
    b.emit_block(0, 0, fn(cond) {
      cond.emit(PushTemp(1, 1))
      cond.emit(PushTemp(1, 2))
      cond.emit_send("<=", 1)
      cond.emit(ReturnTop)
    })
    b.emit_block(0, 0, fn(body) {
      body.emit(PushTemp(1, 0))
      body.emit(PushReceiver)
      body.emit(PushTemp(1, 1))
      body.emit_send("at:", 1)
      body.emit_send("value:", 1)
      body.emit(Pop)
      body.emit(PushTemp(1, 1))
      body.emit(PushSmallInt(1L))
      body.emit_send("+", 1)
      body.emit(StoreTemp(1, 1))
      body.emit(ReturnTop)
    })
    b.emit_send("whileTrue:", 1)
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })

  // Array>>inject: initVal into: binaryBlock  (temps: [0]=initVal, [1]=binaryBlock, [2]=acc)
  add_m(cls_array, "inject:into:", 2, 3, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit(StoreTemp(0, 2))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit_block(1, 0, fn(blk) {
      // blk arg [0] is `each`; depth 1 has initVal(0), binaryBlock(1), acc(2)
      blk.emit(PushTemp(1, 1))
      blk.emit(PushTemp(1, 2))
      blk.emit(PushTemp(0, 0))
      blk.emit_send("value:value:", 2)
      blk.emit(StoreTemp(1, 2))
      blk.emit(ReturnTop)
    })
    b.emit_send("do:", 1)
    b.emit(Pop)
    b.emit(PushTemp(0, 2))
    b.emit(ReturnTop)
  })

  // Array>>detect: predBlock ifNone: noneBlock  (temps: [0]=predBlock, [1]=noneBlock)
  // Exercises non-local return (^each) inside 2-level nested block closures!
  add_m(cls_array, "detect:ifNone:", 2, 2, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit_block(1, 0, fn(outer) {
      // outer arg [0] is `each`; outer depth 1 has predBlock(0)
      outer.emit(PushTemp(1, 0))
      outer.emit(PushTemp(0, 0))
      outer.emit_send("value:", 1)
      outer.emit_block(0, 0, fn(inner) {
        // inner depth 1 is outer env -> `each` is at (1, 0)
        inner.emit(PushTemp(1, 0))
        inner.emit(BlockReturn)
      })
      outer.emit_send("ifTrue:", 1)
      outer.emit(ReturnTop)
    })
    b.emit_send("do:", 1)
    b.emit(Pop)
    b.emit(PushTemp(0, 1))
    b.emit_send("value", 0)
    b.emit(ReturnTop)
  })

  // Array>>anySatisfy: predBlock  (temps: [0]=predBlock)
  // Exercises non-local return (^true) unwinding through do: / whileTrue:
  add_m(cls_array, "anySatisfy:", 1, 1, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit_block(1, 0, fn(outer) {
      outer.emit(PushTemp(1, 0))
      outer.emit(PushTemp(0, 0))
      outer.emit_send("value:", 1)
      outer.emit_block(0, 0, fn(inner) {
        inner.emit(PushBool(true))
        inner.emit(BlockReturn)
      })
      outer.emit_send("ifTrue:", 1)
      outer.emit(ReturnTop)
    })
    b.emit_send("do:", 1)
    b.emit(Pop)
    b.emit(PushBool(false))
    b.emit(ReturnTop)
  })

  // Array>>count: predBlock  (temps: [0]=predBlock, [1]=cnt)
  add_m(cls_array, "count:", 1, 2, pic, fn(b) {
    b.emit(PushSmallInt(0L))
    b.emit(StoreTemp(0, 1))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit_block(1, 0, fn(outer) {
      outer.emit(PushTemp(1, 0))
      outer.emit(PushTemp(0, 0))
      outer.emit_send("value:", 1)
      outer.emit_block(0, 0, fn(inner) {
        inner.emit(PushTemp(2, 1))
        inner.emit(PushSmallInt(1L))
        inner.emit_send("+", 1)
        inner.emit(StoreTemp(2, 1))
        inner.emit(ReturnTop)
      })
      outer.emit_send("ifTrue:", 1)
      outer.emit(ReturnTop)
    })
    b.emit_send("do:", 1)
    b.emit(Pop)
    b.emit(PushTemp(0, 1))
    b.emit(ReturnTop)
  })

  // ---- Shape (abstract base) ----
  add_m(cls_shape, "area", 0, 0, pic, fn(b) {
    b.emit(PushSmallInt(0L))
    b.emit(ReturnTop)
  })
  add_m(cls_shape, "perimeter", 0, 0, pic, fn(b) {
    b.emit(PushSmallInt(0L))
    b.emit(ReturnTop)
  })
  add_m(cls_shape, "accept:", 1, 1, pic, fn(b) {
    b.emit(PushSmallInt(0L))
    b.emit(ReturnTop)
  })
  add_m(cls_shape, "describe", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit_send("area", 0)
    b.emit(PushReceiver)
    b.emit_send("perimeter", 0)
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })

  // ---- Circle (radius[0]) ----
  add_m(cls_circle, "init:", 1, 1, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit(StoreInstVar(0))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })
  add_m(cls_circle, "area", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(Dup)
    b.emit_send("*", 1)
    b.emit(PushSmallInt(314L))
    b.emit_send("*", 1)
    b.emit(PushSmallInt(100L))
    b.emit_send("/", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_circle, "perimeter", 0, 0, pic, fn(b) {
    b.emit(PushSmallInt(628L))
    b.emit(PushInstVar(0))
    b.emit_send("*", 1)
    b.emit(PushSmallInt(100L))
    b.emit_send("/", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_circle, "accept:", 1, 1, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit(PushReceiver)
    b.emit_send("visitCircle:", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_circle, "describe", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit_send("area", 0)
    b.emit(PushSmallInt(3L))
    b.emit_send("*", 1)
    b.emit(PushSmallInt(11L))
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })

  // ---- ColoredCircle (radius[0], color[1]) - exercises SuperSend ----
  add_m(cls_colored_circle, "init:color:", 2, 2, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit(PushTemp(0, 0))
    b.emit_super_send("init:", 1)
    b.emit(Pop)
    b.emit(PushTemp(0, 1))
    b.emit(StoreInstVar(1))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })
  add_m(cls_colored_circle, "area", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit_super_send("area", 0)
    b.emit(PushInstVar(1))
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_colored_circle, "describe", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit_send("area", 0)
    b.emit(PushSmallInt(4L))
    b.emit_send("*", 1)
    b.emit(PushInstVar(1))
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })

  // ---- Rectangle (width[0], height[1]) ----
  add_m(cls_rectangle, "init:height:", 2, 2, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit(StoreInstVar(0))
    b.emit(Pop)
    b.emit(PushTemp(0, 1))
    b.emit(StoreInstVar(1))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })
  add_m(cls_rectangle, "area", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(PushInstVar(1))
    b.emit_send("*", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_rectangle, "perimeter", 0, 0, pic, fn(b) {
    b.emit(PushSmallInt(2L))
    b.emit(PushInstVar(0))
    b.emit(PushInstVar(1))
    b.emit_send("+", 1)
    b.emit_send("*", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_rectangle, "accept:", 1, 1, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit(PushReceiver)
    b.emit_send("visitRectangle:", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_rectangle, "describe", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit_send("area", 0)
    b.emit(PushSmallInt(5L))
    b.emit_send("*", 1)
    b.emit(PushSmallInt(17L))
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })

  // ---- Triangle (base[0], height[1], sideA[2], sideB[3]) ----
  add_m(cls_triangle, "init:height:sideA:sideB:", 4, 4, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit(StoreInstVar(0))
    b.emit(Pop)
    b.emit(PushTemp(0, 1))
    b.emit(StoreInstVar(1))
    b.emit(Pop)
    b.emit(PushTemp(0, 2))
    b.emit(StoreInstVar(2))
    b.emit(Pop)
    b.emit(PushTemp(0, 3))
    b.emit(StoreInstVar(3))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })
  add_m(cls_triangle, "area", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(PushInstVar(1))
    b.emit_send("*", 1)
    b.emit(PushSmallInt(2L))
    b.emit_send("/", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_triangle, "perimeter", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(PushInstVar(2))
    b.emit_send("+", 1)
    b.emit(PushInstVar(3))
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_triangle, "accept:", 1, 1, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit(PushReceiver)
    b.emit_send("visitTriangle:", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_triangle, "describe", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit_send("area", 0)
    b.emit(PushSmallInt(7L))
    b.emit_send("*", 1)
    b.emit(PushSmallInt(23L))
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })

  // ---- Polygon (sides[0], sideLen[1], apothem[2]) ----
  add_m(cls_polygon, "init:len:apothem:", 3, 3, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit(StoreInstVar(0))
    b.emit(Pop)
    b.emit(PushTemp(0, 1))
    b.emit(StoreInstVar(1))
    b.emit(Pop)
    b.emit(PushTemp(0, 2))
    b.emit(StoreInstVar(2))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })
  add_m(cls_polygon, "area", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(PushInstVar(1))
    b.emit_send("*", 1)
    b.emit(PushInstVar(2))
    b.emit_send("*", 1)
    b.emit(PushSmallInt(2L))
    b.emit_send("/", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_polygon, "perimeter", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(PushInstVar(1))
    b.emit_send("*", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_polygon, "accept:", 1, 1, pic, fn(b) {
    b.emit(PushTemp(0, 0))
    b.emit(PushReceiver)
    b.emit_send("visitPolygon:", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_polygon, "describe", 0, 0, pic, fn(b) {
    b.emit(PushReceiver)
    b.emit_send("area", 0)
    b.emit(PushSmallInt(11L))
    b.emit_send("*", 1)
    b.emit(PushSmallInt(29L))
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })

  // ---- AreaVisitor (total[0], weighted[1]) ----
  add_m(cls_visitor, "init", 0, 0, pic, fn(b) {
    b.emit(PushSmallInt(0L))
    b.emit(StoreInstVar(0))
    b.emit(Pop)
    b.emit(PushSmallInt(0L))
    b.emit(StoreInstVar(1))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })

  let emit_visit = fn(sel : String, weight : Int64) {
    add_m(cls_visitor, sel, 1, 2, pic, fn(b) {
      // temp[0] = shape, temp[1] = area
      b.emit(PushTemp(0, 0))
      b.emit_send("area", 0)
      b.emit(StoreTemp(0, 1))
      b.emit(Pop)
      b.emit(PushInstVar(0))
      b.emit(PushTemp(0, 1))
      b.emit_send("+", 1)
      b.emit(StoreInstVar(0))
      b.emit(Pop)
      b.emit(PushInstVar(1))
      b.emit(PushTemp(0, 1))
      b.emit(PushSmallInt(weight))
      b.emit_send("*", 1)
      b.emit_send("+", 1)
      b.emit(StoreInstVar(1))
      b.emit(Pop)
      b.emit(PushTemp(0, 1))
      b.emit(ReturnTop)
    })
  }
  emit_visit("visitCircle:", 2L)
  emit_visit("visitRectangle:", 3L)
  emit_visit("visitTriangle:", 5L)
  emit_visit("visitPolygon:", 7L)

  add_m(cls_visitor, "total", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(ReturnTop)
  })
  add_m(cls_visitor, "weighted", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(1))
    b.emit(ReturnTop)
  })

  // ---- Accumulator (sum[0], count[1], hash[2]) ----
  add_m(cls_accum, "init", 0, 0, pic, fn(b) {
    b.emit(PushSmallInt(0L))
    b.emit(StoreInstVar(0))
    b.emit(Pop)
    b.emit(PushSmallInt(0L))
    b.emit(StoreInstVar(1))
    b.emit(Pop)
    b.emit(PushSmallInt(17L))
    b.emit(StoreInstVar(2))
    b.emit(Pop)
    b.emit(PushReceiver)
    b.emit(ReturnTop)
  })
  add_m(cls_accum, "add:", 1, 1, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(PushTemp(0, 0))
    b.emit_send("+", 1)
    b.emit(StoreInstVar(0))
    b.emit(Pop)
    b.emit(PushInstVar(1))
    b.emit(PushSmallInt(1L))
    b.emit_send("+", 1)
    b.emit(StoreInstVar(1))
    b.emit(Pop)
    b.emit(PushInstVar(2))
    b.emit(PushSmallInt(31L))
    b.emit_send("*", 1)
    b.emit(PushTemp(0, 0))
    b.emit_send("+", 1)
    b.emit(PushInstVar(1))
    b.emit_send("+", 1)
    b.emit(StoreInstVar(2))
    b.emit(Pop)
    b.emit(PushInstVar(0))
    b.emit(ReturnTop)
  })
  add_m(cls_accum, "sum", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(ReturnTop)
  })
  add_m(cls_accum, "count", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(1))
    b.emit(ReturnTop)
  })
  add_m(cls_accum, "hash", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(2))
    b.emit(ReturnTop)
  })
  add_m(cls_accum, "describe", 0, 0, pic, fn(b) {
    b.emit(PushInstVar(0))
    b.emit(PushInstVar(1))
    b.emit(PushSmallInt(13L))
    b.emit_send("*", 1)
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })
  add_m(cls_accum, "doesNotUnderstand:", 1, 1, pic, fn(b) {
    // hash := hash + (aMessage selector size * 100) + aMessage arguments size
    b.emit(PushInstVar(2))
    b.emit(PushTemp(0, 0))
    b.emit_send("selector", 0)
    b.emit_send("size", 0)
    b.emit(PushSmallInt(100L))
    b.emit_send("*", 1)
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 0))
    b.emit_send("arguments", 0)
    b.emit_send("size", 0)
    b.emit_send("+", 1)
    b.emit(StoreInstVar(2))
    b.emit(ReturnTop)
  })

  // ---- BenchmarkDriver (shapes[0], visitor[1], accum[2]) ----
  // Prototypes placed in literals so Smalltalk bytecode creates fresh WasmGC objects via `basicNew` / `newSize:`
  add_m(cls_driver, "runAll", 0, 14, pic, fn(b) {
    let lit_arr = b.add_literal(StArray([]))
    let lit_circle = b.add_literal(cls_circle.new_instance())
    let lit_rect = b.add_literal(cls_rectangle.new_instance())
    let lit_tri = b.add_literal(cls_triangle.new_instance())
    let lit_poly = b.add_literal(cls_polygon.new_instance())
    let lit_colored = b.add_literal(cls_colored_circle.new_instance())
    let lit_visitor = b.add_literal(cls_visitor.new_instance())
    let lit_accum = b.add_literal(cls_accum.new_instance())
    let lit_obj = b.add_literal(cls_object.new_instance())

    // Temp slots:
    // 0: i, 1: kind, 2: obj, 3: polySum, 4: injSum, 5: det1, 6: det2,
    // 7: anyOk, 8: cntLarge, 9: coloredArr, 10: coloredSum,
    // 11: megaArr, 12: megaSum, 13: dnuRes

    // shapes := ArrayProto newSize: 64
    b.emit(PushLiteral(lit_arr))
    b.emit(PushSmallInt(64L))
    b.emit_send("newSize:", 1)
    b.emit(StoreInstVar(0))
    b.emit(Pop)

    // visitor := VisitorProto basicNew init
    b.emit(PushLiteral(lit_visitor))
    b.emit_send("basicNew", 0)
    b.emit_send("init", 0)
    b.emit(StoreInstVar(1))
    b.emit(Pop)

    // accum := AccumProto basicNew init
    b.emit(PushLiteral(lit_accum))
    b.emit_send("basicNew", 0)
    b.emit_send("init", 0)
    b.emit(StoreInstVar(2))
    b.emit(Pop)

    // Populate 64 heterogeneous shapes across 4 classes (Circle, Rectangle, Triangle, Polygon)
    // i := 1
    b.emit(PushSmallInt(1L))
    b.emit(StoreTemp(0, 0))
    b.emit(Pop)

    let loop_build_start = b.pc()
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(64L))
    b.emit_send("<=", 1)
    let j_build_end = b.emit_jump_if_false_placeholder()

    // kind := i \\ 4
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(4L))
    b.emit_send("\\\\", 1)
    b.emit(StoreTemp(0, 1))
    b.emit(Pop)

    // if kind == 0 -> Circle(radius = 3 + (i \\ 13))
    b.emit(PushTemp(0, 1))
    b.emit(PushSmallInt(0L))
    b.emit_send("=", 1)
    let j_not_0 = b.emit_jump_if_false_placeholder()
    b.emit(PushLiteral(lit_circle))
    b.emit_send("basicNew", 0)
    b.emit(PushSmallInt(3L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(13L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit_send("init:", 1)
    b.emit(StoreTemp(0, 2))
    b.emit(Pop)
    let j_done_0 = b.emit_jump_placeholder()

    // if kind == 1 -> Rectangle(w = 4 + (i \\ 15), h = 5 + (i \\ 11))
    b.patch_jump(j_not_0)
    b.emit(PushTemp(0, 1))
    b.emit(PushSmallInt(1L))
    b.emit_send("=", 1)
    let j_not_1 = b.emit_jump_if_false_placeholder()
    b.emit(PushLiteral(lit_rect))
    b.emit_send("basicNew", 0)
    b.emit(PushSmallInt(4L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(15L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit(PushSmallInt(5L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(11L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit_send("init:height:", 2)
    b.emit(StoreTemp(0, 2))
    b.emit(Pop)
    let j_done_1 = b.emit_jump_placeholder()

    // if kind == 2 -> Triangle(base = 6 + (i \\ 14), h = 4 + (i \\ 9), sA = 7 + (i \\ 8), sB = 8 + (i \\ 7))
    b.patch_jump(j_not_1)
    b.emit(PushTemp(0, 1))
    b.emit(PushSmallInt(2L))
    b.emit_send("=", 1)
    let j_not_2 = b.emit_jump_if_false_placeholder()
    b.emit(PushLiteral(lit_tri))
    b.emit_send("basicNew", 0)
    b.emit(PushSmallInt(6L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(14L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit(PushSmallInt(4L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(9L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit(PushSmallInt(7L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(8L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit(PushSmallInt(8L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(7L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit_send("init:height:sideA:sideB:", 4)
    b.emit(StoreTemp(0, 2))
    b.emit(Pop)
    let j_done_2 = b.emit_jump_placeholder()

    // else -> Polygon(sides = 5 + (i \\ 4), len = 3 + (i \\ 6), apothem = 4 + (i \\ 5))
    b.patch_jump(j_not_2)
    b.emit(PushLiteral(lit_poly))
    b.emit_send("basicNew", 0)
    b.emit(PushSmallInt(5L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(4L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit(PushSmallInt(3L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(6L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit(PushSmallInt(4L))
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(5L))
    b.emit_send("\\\\", 1)
    b.emit_send("+", 1)
    b.emit_send("init:len:apothem:", 3)
    b.emit(StoreTemp(0, 2))
    b.emit(Pop)

    b.patch_jump(j_done_0)
    b.patch_jump(j_done_1)
    b.patch_jump(j_done_2)

    // shapes at: i put: obj
    b.emit(PushInstVar(0))
    b.emit(PushTemp(0, 0))
    b.emit(PushTemp(0, 2))
    b.emit_send("at:put:", 2)
    b.emit(Pop)

    // i := i + 1
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(1L))
    b.emit_send("+", 1)
    b.emit(StoreTemp(0, 0))
    b.emit(Pop)
    let j_back = b.emit_jump_placeholder()
    b.patch_jump_to(j_back, loop_build_start)
    b.patch_jump(j_build_end)

    // Pass 1: Polymorphic do: with area, perimeter, and visitor double-dispatch
    b.emit(PushSmallInt(0L))
    b.emit(StoreTemp(0, 3))
    b.emit(Pop)
    b.emit(PushInstVar(0))
    b.emit_block(1, 0, fn(blk) {
      // blk arg(0) = s; outer temp(1, 3) = polySum; receiver instVar(1) = visitor
      blk.emit(PushTemp(1, 3))
      blk.emit(PushTemp(0, 0))
      blk.emit_send("area", 0)
      blk.emit_send("+", 1)
      blk.emit(PushTemp(0, 0))
      blk.emit_send("perimeter", 0)
      blk.emit_send("+", 1)
      blk.emit(StoreTemp(1, 3))
      blk.emit(Pop)
      blk.emit(PushTemp(0, 0))
      blk.emit(PushInstVar(1))
      blk.emit_send("accept:", 1)
      blk.emit(ReturnTop)
    })
    b.emit_send("do:", 1)
    b.emit(Pop)

    // Pass 2: inject:into: (nested closure capturing accumulator)
    b.emit(PushInstVar(0))
    b.emit(PushSmallInt(0L))
    b.emit_block(2, 0, fn(blk) {
      // arg(0)=acc, arg(1)=s
      blk.emit(PushTemp(0, 0))
      blk.emit(PushTemp(0, 1))
      blk.emit_send("area", 0)
      blk.emit_send("+", 1)
      blk.emit(ReturnTop)
    })
    b.emit_send("inject:into:", 2)
    b.emit(StoreTemp(0, 4))
    b.emit(Pop)

    // Pass 3: detect:ifNone: (triggers NonLocalReturn when found, plus ifNone fallback)
    b.emit(PushInstVar(0))
    b.emit_block(1, 0, fn(blk) {
      blk.emit(PushTemp(0, 0))
      blk.emit_send("area", 0)
      blk.emit(PushSmallInt(250L))
      blk.emit_send(">", 1)
      blk.emit(ReturnTop)
    })
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushInstVar(0))
      blk.emit(PushSmallInt(1L))
      b.emit_send("at:", 1)
      blk.emit(ReturnTop)
    })
    b.emit_send("detect:ifNone:", 2)
    b.emit_send("area", 0)
    b.emit(StoreTemp(0, 5))
    b.emit(Pop)

    b.emit(PushInstVar(0))
    b.emit_block(1, 0, fn(blk) {
      blk.emit(PushTemp(0, 0))
      blk.emit_send("area", 0)
      blk.emit(PushSmallInt(999999L))
      blk.emit_send(">", 1)
      blk.emit(ReturnTop)
    })
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushInstVar(0))
      blk.emit(PushSmallInt(2L))
      b.emit_send("at:", 1)
      blk.emit(ReturnTop)
    })
    b.emit_send("detect:ifNone:", 2)
    b.emit_send("perimeter", 0)
    b.emit(StoreTemp(0, 6))
    b.emit(Pop)

    // Pass 4: anySatisfy: (non-local return ^true) and count: (between:and: on Magnitude)
    b.emit(PushInstVar(0))
    b.emit_block(1, 0, fn(blk) {
      blk.emit(PushTemp(0, 0))
      blk.emit_send("perimeter", 0)
      blk.emit(PushSmallInt(60L))
      blk.emit_send(">", 1)
      blk.emit(ReturnTop)
    })
    b.emit_send("anySatisfy:", 1)
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushSmallInt(100L))
      blk.emit(ReturnTop)
    })
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushSmallInt(0L))
      blk.emit(ReturnTop)
    })
    b.emit_send("ifTrue:ifFalse:", 2)
    b.emit(StoreTemp(0, 7))
    b.emit(Pop)

    b.emit(PushInstVar(0))
    b.emit_block(1, 0, fn(blk) {
      blk.emit(PushTemp(0, 0))
      blk.emit_send("area", 0)
      blk.emit(PushSmallInt(50L))
      blk.emit(PushSmallInt(400L))
      blk.emit_send("between:and:", 2)
      blk.emit(ReturnTop)
    })
    b.emit_send("count:", 1)
    b.emit(StoreTemp(0, 8))
    b.emit(Pop)

    // Pass 5: ColoredCircle array exercising SuperSend (init:color: and area)
    b.emit(PushLiteral(lit_arr))
    b.emit(PushSmallInt(10L))
    b.emit_send("newSize:", 1)
    b.emit(StoreTemp(0, 9))
    b.emit(Pop)

    b.emit(PushSmallInt(1L))
    b.emit(StoreTemp(0, 0))
    b.emit(Pop)
    let loop_cc_start = b.pc()
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(10L))
    b.emit_send("<=", 1)
    let j_cc_end = b.emit_jump_if_false_placeholder()
    b.emit(PushTemp(0, 9))
    b.emit(PushTemp(0, 0))
    b.emit(PushLiteral(lit_colored))
    b.emit_send("basicNew", 0)
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(2L))
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(7L))
    b.emit_send("*", 1)
    b.emit_send("init:color:", 2)
    b.emit_send("at:put:", 2)
    b.emit(Pop)
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(1L))
    b.emit_send("+", 1)
    b.emit(StoreTemp(0, 0))
    b.emit(Pop)
    let j_cc_back = b.emit_jump_placeholder()
    b.patch_jump_to(j_cc_back, loop_cc_start)
    b.patch_jump(j_cc_end)

    b.emit(PushSmallInt(0L))
    b.emit(StoreTemp(0, 10))
    b.emit(Pop)
    b.emit(PushTemp(0, 9))
    b.emit_block(1, 0, fn(blk) {
      blk.emit(PushTemp(1, 10))
      blk.emit(PushTemp(0, 0))
      blk.emit_send("area", 0)
      blk.emit_send("+", 1)
      blk.emit(StoreTemp(1, 10))
      blk.emit(ReturnTop)
    })
    b.emit_send("do:", 1)
    b.emit(Pop)

    // Pass 6: Accumulator with timesRepeat: + doesNotUnderstand:
    b.emit(PushSmallInt(12L))
    b.emit_block(0, 0, fn(blk) {
      blk.emit(PushInstVar(2))
      blk.emit(PushTemp(1, 3))
      blk.emit(PushSmallInt(97L))
      b.emit_send("\\\\", 1)
      blk.emit(PushSmallInt(1L))
      b.emit_send("+", 1)
      blk.emit_send("add:", 1)
      blk.emit(ReturnTop)
    })
    b.emit_send("timesRepeat:", 1)
    b.emit(Pop)

    // Trigger doesNotUnderstand: on Accumulator and on Object
    b.emit(PushInstVar(2))
    b.emit(PushSmallInt(42L))
    b.emit(PushSmallInt(99L))
    b.emit_send("mysterySelector:with:", 2)
    b.emit(StoreTemp(0, 13))
    b.emit(Pop)

    // Pass 7: Megamorphic call site (`describe` across 7 distinct classes in one array!)
    b.emit(PushLiteral(lit_arr))
    b.emit(PushSmallInt(28L))
    b.emit_send("newSize:", 1)
    b.emit(StoreTemp(0, 11))
    b.emit(Pop)

    // Fill 28 slots cycling 7 classes (4 cycles -> exercises Poly overflow into Megamorphic + mega_hits!)
    b.emit(PushSmallInt(0L))
    b.emit(StoreTemp(0, 0))
    b.emit(Pop)
    let loop_m_fill = b.pc()
    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(4L))
    b.emit_send("<", 1)
    let j_m_fill_end = b.emit_jump_if_false_placeholder()

    // base idx = i * 7
    let emit_set_mega = fn(offset : Int64, push_val : (MethodBuilder) -> Unit) {
      b.emit(PushTemp(0, 11))
      b.emit(PushTemp(0, 0))
      b.emit(PushSmallInt(7L))
      b.emit_send("*", 1)
      b.emit(PushSmallInt(offset))
      b.emit_send("+", 1)
      push_val(b)
      b.emit_send("at:put:", 2)
      b.emit(Pop)
    }
    // 1: Circle
    emit_set_mega(1L, fn(bb) {
      bb.emit(PushInstVar(0))
      bb.emit(PushSmallInt(1L))
      bb.emit_send("at:", 1)
    })
    // 2: Rectangle
    emit_set_mega(2L, fn(bb) {
      bb.emit(PushInstVar(0))
      bb.emit(PushSmallInt(2L))
      bb.emit_send("at:", 1)
    })
    // 3: Triangle
    emit_set_mega(3L, fn(bb) {
      bb.emit(PushInstVar(0))
      bb.emit(PushSmallInt(3L))
      bb.emit_send("at:", 1)
    })
    // 4: Polygon
    emit_set_mega(4L, fn(bb) {
      bb.emit(PushInstVar(0))
      bb.emit(PushSmallInt(4L))
      bb.emit_send("at:", 1)
    })
    // 5: ColoredCircle
    emit_set_mega(5L, fn(bb) {
      bb.emit(PushTemp(0, 9))
      bb.emit(PushSmallInt(1L))
      bb.emit_send("at:", 1)
    })
    // 6: Accumulator
    emit_set_mega(6L, fn(bb) { bb.emit(PushInstVar(2)) })
    // 7: Object / SmallInteger (alternate or SmallInteger)
    emit_set_mega(7L, fn(bb) {
      bb.emit(PushLiteral(lit_obj))
      bb.emit_send("yourself", 0)
    })

    b.emit(PushTemp(0, 0))
    b.emit(PushSmallInt(1L))
    b.emit_send("+", 1)
    b.emit(StoreTemp(0, 0))
    b.emit(Pop)
    let j_m_fill_back = b.emit_jump_placeholder()
    b.patch_jump_to(j_m_fill_back, loop_m_fill)
    b.patch_jump(j_m_fill_end)

    // Sum `describe` across megaArr using `do:` (same PIC slot sees 7 classes -> Megamorphic!)
    b.emit(PushSmallInt(0L))
    b.emit(StoreTemp(0, 12))
    b.emit(Pop)
    b.emit(PushTemp(0, 11))
    b.emit_block(1, 0, fn(blk) {
      blk.emit(PushTemp(1, 12))
      blk.emit(PushTemp(0, 0))
      blk.emit_send("describe", 0)
      blk.emit_send("+", 1)
      blk.emit(StoreTemp(1, 12))
      blk.emit(ReturnTop)
    })
    b.emit_send("do:", 1)
    b.emit(Pop)

    // Also include SmallInteger>>describe & min:/max:/abs to exercise Magnitude & SmallInt
    b.emit(PushSmallInt(-19L))
    b.emit_send("abs", 0)
    b.emit_send("describe", 0)
    b.emit(PushSmallInt(15L))
    b.emit_send("min:", 1)
    b.emit(PushSmallInt(10L))
    b.emit_send("max:", 1)

    // Combine final Smalltalk checksum
    b.emit(PushTemp(0, 3)) // polySum
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 4)) // injSum
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 5)) // det1
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 6)) // det2
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 7)) // anyOk (100)
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 8)) // cntLarge
    b.emit(PushSmallInt(17L))
    b.emit_send("*", 1)
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 10)) // coloredSum
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 12)) // megaSum
    b.emit_send("+", 1)
    b.emit(PushTemp(0, 13)) // dnuRes
    b.emit_send("+", 1)
    b.emit(PushInstVar(1))
    b.emit_send("total", 0)
    b.emit_send("+", 1)
    b.emit(PushInstVar(1))
    b.emit_send("weighted", 0)
    b.emit_send("+", 1)
    b.emit(PushInstVar(2))
    b.emit_send("sum", 0)
    b.emit_send("+", 1)
    b.emit(PushInstVar(2))
    b.emit_send("hash", 0)
    b.emit_send("+", 1)
    b.emit(ReturnTop)
  })

  let vm = StVm::new(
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
  )
  { vm, cls_driver }
}
