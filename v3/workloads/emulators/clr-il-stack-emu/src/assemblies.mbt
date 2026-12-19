/// Embedded .NET CLR IL Assemblies:
/// - Exception hierarchy & AppException
/// - Generics: Pair<K,V>, IComparer<T>, PairKeyComparer, List<T>, GenericUtil
/// - Ref-struct Span<T> zero-copy sliding-window parser & bounds checks
/// - Nested try/catch/finally resource cleanup & Rethrow/Leave unwinding
/// - Invalid IL snippets for verifier negative testing

pub fn build_clr_metadata() -> ClrMetadata {
  let meta = ClrMetadata::new()

  let t_obj = TObject
  let t_ex = TClass("System.Exception", [])
  let t_sysex = TClass("System.SystemException", [])
  let t_ioor = TClass("System.IndexOutOfRangeException", [])
  let t_aoor = TClass("System.ArgumentOutOfRangeException", [])
  let t_icast = TClass("System.InvalidCastException", [])
  let t_nref = TClass("System.NullReferenceException", [])
  let t_div0 = TClass("System.DivideByZeroException", [])
  let t_appex = TClass("Bench.AppException", [])

  let def_ex_class = fn(name : String, base : ClrType) {
    let b = IlBuilder::new()
    b.emit(Ret)
    let (code, eh) = b.build()
    meta.define_type({
      name,
      is_value_type: false,
      is_ref_struct: false,
      is_interface: false,
      generic_param_count: 0,
      base_type: Some(base),
      interfaces: [],
      fields: [],
      methods: [
        {
          name: ".ctor",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TVoid,
          local_types: [],
          max_stack: 2,
          code,
          eh_clauses: eh,
        },
      ],
    })
  }

  def_ex_class("System.Exception", t_obj)
  def_ex_class("System.SystemException", t_ex)
  def_ex_class("System.IndexOutOfRangeException", t_sysex)
  def_ex_class("System.ArgumentOutOfRangeException", t_sysex)
  def_ex_class("System.InvalidCastException", t_sysex)
  def_ex_class("System.NullReferenceException", t_sysex)
  def_ex_class("System.DivideByZeroException", t_sysex)
  def_ex_class("Bench.AppException", t_ex)

  // ------------------------------------------------------------------
  // Bench.Pair`2<K, V> (value type struct)
  // ------------------------------------------------------------------
  let t_pair_open = TValueType("Bench.Pair`2", [TGenericParam(0), TGenericParam(1)])
  {
    let ctor = IlBuilder::new()
    ctor.emit(LdArg(0))
    ctor.emit(LdArg(1))
    ctor.emit(StFld(fref(t_pair_open, "_key")))
    ctor.emit(LdArg(0))
    ctor.emit(LdArg(2))
    ctor.emit(StFld(fref(t_pair_open, "_val")))
    ctor.emit(Ret)
    let (c_code, c_eh) = ctor.build()

    let get_key = IlBuilder::new()
    get_key.emit(LdArg(0))
    get_key.emit(LdFld(fref(t_pair_open, "_key")))
    get_key.emit(Ret)
    let (gk_code, gk_eh) = get_key.build()

    let get_val = IlBuilder::new()
    get_val.emit(LdArg(0))
    get_val.emit(LdFld(fref(t_pair_open, "_val")))
    get_val.emit(Ret)
    let (gv_code, gv_eh) = get_val.build()

    meta.define_type({
      name: "Bench.Pair`2",
      is_value_type: true,
      is_ref_struct: false,
      is_interface: false,
      generic_param_count: 2,
      base_type: Some(t_obj),
      interfaces: [],
      fields: [
        { name: "_key", field_type: TGenericParam(0), is_static: false },
        { name: "_val", field_type: TGenericParam(1), is_static: false },
      ],
      methods: [
        {
          name: ".ctor",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [TGenericParam(0), TGenericParam(1)],
          return_type: TVoid,
          local_types: [],
          max_stack: 4,
          code: c_code,
          eh_clauses: c_eh,
        },
        {
          name: "GetKey",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TGenericParam(0),
          local_types: [],
          max_stack: 2,
          code: gk_code,
          eh_clauses: gk_eh,
        },
        {
          name: "GetVal",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TGenericParam(1),
          local_types: [],
          max_stack: 2,
          code: gv_code,
          eh_clauses: gv_eh,
        },
      ],
    })
  }

  // ------------------------------------------------------------------
  // Bench.IComparer`1<T> (generic interface)
  // ------------------------------------------------------------------
  meta.define_type({
    name: "Bench.IComparer`1",
    is_value_type: false,
    is_ref_struct: false,
    is_interface: true,
    generic_param_count: 1,
    base_type: None,
    interfaces: [],
    fields: [],
    methods: [
      {
        name: "Compare",
        generic_param_count: 0,
        is_static: false,
        is_virtual: true,
        is_abstract: true,
        param_types: [TGenericParam(0), TGenericParam(0)],
        return_type: TInt32,
        local_types: [],
        max_stack: 2,
        code: [],
        eh_clauses: [],
      },
    ],
  })

  // ------------------------------------------------------------------
  // Bench.PairKeyComparer : IComparer<Pair<int32, int64>>
  // ------------------------------------------------------------------
  let t_pair_i32_i64 = TValueType("Bench.Pair`2", [TInt32, TInt64])
  {
    let ctor = IlBuilder::new()
    ctor.emit(Ret)
    let (c_code, c_eh) = ctor.build()

    // Compare(Pair<i32,i64> a, Pair<i32,i64> b) -> a.GetKey() - b.GetKey()
    let cmp = IlBuilder::new()
    cmp.emit(LdArg(1))
    cmp.emit(Call(mref(t_pair_i32_i64, "GetKey")))
    cmp.emit(LdArg(2))
    cmp.emit(Call(mref(t_pair_i32_i64, "GetKey")))
    cmp.emit(Sub)
    cmp.emit(Ret)
    let (cmp_code, cmp_eh) = cmp.build()

    meta.define_type({
      name: "Bench.PairKeyComparer",
      is_value_type: false,
      is_ref_struct: false,
      is_interface: false,
      generic_param_count: 0,
      base_type: Some(t_obj),
      interfaces: [TClass("Bench.IComparer`1", [t_pair_i32_i64])],
      fields: [],
      methods: [
        {
          name: ".ctor",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TVoid,
          local_types: [],
          max_stack: 2,
          code: c_code,
          eh_clauses: c_eh,
        },
        {
          name: "Compare",
          generic_param_count: 0,
          is_static: false,
          is_virtual: true,
          is_abstract: false,
          param_types: [t_pair_i32_i64, t_pair_i32_i64],
          return_type: TInt32,
          local_types: [],
          max_stack: 4,
          code: cmp_code,
          eh_clauses: cmp_eh,
        },
      ],
    })
  }

  // ------------------------------------------------------------------
  // Bench.List`1<T> (generic dynamic array + virtual interface Sort)
  // ------------------------------------------------------------------
  let t_list_open = TClass("Bench.List`1", [TGenericParam(0)])
  let t_icmp_t = TClass("Bench.IComparer`1", [TGenericParam(0)])
  {
    let ctor = IlBuilder::new()
    ctor.emit(LdArg(0))
    ctor.emit(LdcI4(8))
    ctor.emit(NewArr(TGenericParam(0)))
    ctor.emit(StFld(fref(t_list_open, "_items")))
    ctor.emit(LdArg(0))
    ctor.emit(LdcI4(0))
    ctor.emit(StFld(fref(t_list_open, "_count")))
    ctor.emit(Ret)
    let (c_code, c_eh) = ctor.build()

    // Add(T item): grows array 2x when _count == _items.Length
    let add = IlBuilder::new()
    let l_store = add.new_label()
    let l_copy = add.new_label()
    let l_copy_done = add.new_label()
    // locals: 0 = new_arr, 1 = idx
    add.emit(LdArg(0))
    add.emit(LdFld(fref(t_list_open, "_count")))
    add.emit(LdArg(0))
    add.emit(LdFld(fref(t_list_open, "_items")))
    add.emit(LdLen)
    add.blt(l_store)
    // Resize: new_arr = new T[_items.Length * 2]
    add.emit(LdArg(0))
    add.emit(LdFld(fref(t_list_open, "_items")))
    add.emit(LdLen)
    add.emit(LdcI4(2))
    add.emit(Mul)
    add.emit(NewArr(TGenericParam(0)))
    add.emit(StLoc(0))
    add.emit(LdcI4(0))
    add.emit(StLoc(1))

    add.bind(l_copy)
    add.emit(LdLoc(1))
    add.emit(LdArg(0))
    add.emit(LdFld(fref(t_list_open, "_count")))
    add.blt(add.new_label()) // wait: let's write clean branch labels
    // Redo Add cleanly with explicit labels
    let add2 = IlBuilder::new()
    let la_store = add2.new_label()
    let la_loop = add2.new_label()
    let la_done = add2.new_label()
    add2.emit(LdArg(0))
    add2.emit(LdFld(fref(t_list_open, "_count")))
    add2.emit(LdArg(0))
    add2.emit(LdFld(fref(t_list_open, "_items")))
    add2.emit(LdLen)
    add2.blt(la_store)

    add2.emit(LdArg(0))
    add2.emit(LdFld(fref(t_list_open, "_items")))
    add2.emit(LdLen)
    add2.emit(LdcI4(2))
    add2.emit(Mul)
    add2.emit(NewArr(TGenericParam(0)))
    add2.emit(StLoc(0))
    add2.emit(LdcI4(0))
    add2.emit(StLoc(1))

    add2.bind(la_loop)
    add2.emit(LdLoc(1))
    add2.emit(LdArg(0))
    add2.emit(LdFld(fref(t_list_open, "_count")))
    add2.emit(Clt)
    add2.brfalse(la_done)
    add2.emit(LdLoc(0))
    add2.emit(LdLoc(1))
    add2.emit(LdArg(0))
    add2.emit(LdFld(fref(t_list_open, "_items")))
    add2.emit(LdLoc(1))
    add2.emit(LdElem(TGenericParam(0)))
    add2.emit(StElem(TGenericParam(0)))
    add2.emit(LdLoc(1))
    add2.emit(LdcI4(1))
    add2.emit(Add)
    add2.emit(StLoc(1))
    add2.br(la_loop)

    add2.bind(la_done)
    add2.emit(LdArg(0))
    add2.emit(LdLoc(0))
    add2.emit(StFld(fref(t_list_open, "_items")))

    add2.bind(la_store)
    add2.emit(LdArg(0))
    add2.emit(LdFld(fref(t_list_open, "_items")))
    add2.emit(LdArg(0))
    add2.emit(LdFld(fref(t_list_open, "_count")))
    add2.emit(LdArg(1))
    add2.emit(StElem(TGenericParam(0)))
    add2.emit(LdArg(0))
    add2.emit(LdArg(0))
    add2.emit(LdFld(fref(t_list_open, "_count")))
    add2.emit(LdcI4(1))
    add2.emit(Add)
    add2.emit(StFld(fref(t_list_open, "_count")))
    add2.emit(Ret)
    let (add_code, add_eh) = add2.build()
    let _ = (l_store, l_copy, l_copy_done)

    // Get(int32 i) -> T
    let get_m = IlBuilder::new()
    let lg_ok = get_m.new_label()
    get_m.emit(LdArg(1))
    get_m.emit(LdcI4(0))
    get_m.emit(Clt)
    get_m.brtrue(get_m.new_label()) // redo cleanly
    let get2 = IlBuilder::new()
    let lg_throw = get2.new_label()
    let lg_ok2 = get2.new_label()
    get2.emit(LdArg(1))
    get2.emit(LdcI4(0))
    get2.blt(lg_throw)
    get2.emit(LdArg(1))
    get2.emit(LdArg(0))
    get2.emit(LdFld(fref(t_list_open, "_count")))
    get2.blt(lg_ok2)
    get2.bind(lg_throw)
    get2.emit(NewObj(mref(t_ioor, ".ctor")))
    get2.emit(Throw)
    get2.bind(lg_ok2)
    get2.emit(LdArg(0))
    get2.emit(LdFld(fref(t_list_open, "_items")))
    get2.emit(LdArg(1))
    get2.emit(LdElem(TGenericParam(0)))
    get2.emit(Ret)
    let (get_code, get_eh) = get2.build()
    let _ = lg_ok

    // Count() -> int32
    let cnt = IlBuilder::new()
    cnt.emit(LdArg(0))
    cnt.emit(LdFld(fref(t_list_open, "_count")))
    cnt.emit(Ret)
    let (cnt_code, cnt_eh) = cnt.build()

    // Sort(IComparer<T> cmp) -> insertion sort using CallVirt(IComparer<T>.Compare)
    // locals: 0=i(i32), 1=j(i32), 2=key(T), 3=tmp(T)
    let sort = IlBuilder::new()
    let ls_outer = sort.new_label()
    let ls_inner = sort.new_label()
    let ls_inner_end = sort.new_label()
    let ls_done = sort.new_label()

    sort.emit(LdcI4(1))
    sort.emit(StLoc(0))
    sort.bind(ls_outer)
    sort.emit(LdLoc(0))
    sort.emit(LdArg(0))
    sort.emit(LdFld(fref(t_list_open, "_count")))
    sort.emit(Clt)
    sort.brfalse(ls_done)
    // key = _items[i]; j = i - 1
    sort.emit(LdArg(0))
    sort.emit(LdFld(fref(t_list_open, "_items")))
    sort.emit(LdLoc(0))
    sort.emit(LdElem(TGenericParam(0)))
    sort.emit(StLoc(2))
    sort.emit(LdLoc(0))
    sort.emit(LdcI4(1))
    sort.emit(Sub)
    sort.emit(StLoc(1))

    sort.bind(ls_inner)
    sort.emit(LdLoc(1))
    sort.emit(LdcI4(0))
    sort.blt(ls_inner_end)
    // tmp = _items[j]
    sort.emit(LdArg(0))
    sort.emit(LdFld(fref(t_list_open, "_items")))
    sort.emit(LdLoc(1))
    sort.emit(LdElem(TGenericParam(0)))
    sort.emit(StLoc(3))
    // if cmp.Compare(tmp, key) > 0: shift
    sort.emit(LdArg(1))
    sort.emit(LdLoc(3))
    sort.emit(LdLoc(2))
    sort.emit(CallVirt(mref(t_icmp_t, "Compare")))
    sort.emit(LdcI4(0))
    sort.emit(Cgt)
    sort.brfalse(ls_inner_end)
    // _items[j + 1] = tmp
    sort.emit(LdArg(0))
    sort.emit(LdFld(fref(t_list_open, "_items")))
    sort.emit(LdLoc(1))
    sort.emit(LdcI4(1))
    sort.emit(Add)
    sort.emit(LdLoc(3))
    sort.emit(StElem(TGenericParam(0)))
    sort.emit(LdLoc(1))
    sort.emit(LdcI4(1))
    sort.emit(Sub)
    sort.emit(StLoc(1))
    sort.br(ls_inner)

    sort.bind(ls_inner_end)
    // _items[j + 1] = key
    sort.emit(LdArg(0))
    sort.emit(LdFld(fref(t_list_open, "_items")))
    sort.emit(LdLoc(1))
    sort.emit(LdcI4(1))
    sort.emit(Add)
    sort.emit(LdLoc(2))
    sort.emit(StElem(TGenericParam(0)))
    sort.emit(LdLoc(0))
    sort.emit(LdcI4(1))
    sort.emit(Add)
    sort.emit(StLoc(0))
    sort.br(ls_outer)

    sort.bind(ls_done)
    sort.emit(Ret)
    let (sort_code, sort_eh) = sort.build()

    meta.define_type({
      name: "Bench.List`1",
      is_value_type: false,
      is_ref_struct: false,
      is_interface: false,
      generic_param_count: 1,
      base_type: Some(t_obj),
      interfaces: [],
      fields: [
        { name: "_items", field_type: TArray(TGenericParam(0)), is_static: false },
        { name: "_count", field_type: TInt32, is_static: false },
      ],
      methods: [
        {
          name: ".ctor",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TVoid,
          local_types: [],
          max_stack: 4,
          code: c_code,
          eh_clauses: c_eh,
        },
        {
          name: "Add",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [TGenericParam(0)],
          return_type: TVoid,
          local_types: [TArray(TGenericParam(0)), TInt32],
          max_stack: 6,
          code: add_code,
          eh_clauses: add_eh,
        },
        {
          name: "Get",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [TInt32],
          return_type: TGenericParam(0),
          local_types: [],
          max_stack: 4,
          code: get_code,
          eh_clauses: get_eh,
        },
        {
          name: "Count",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TInt32,
          local_types: [],
          max_stack: 2,
          code: cnt_code,
          eh_clauses: cnt_eh,
        },
        {
          name: "Sort",
          generic_param_count: 0,
          is_static: false,
          is_virtual: true,
          is_abstract: false,
          param_types: [t_icmp_t],
          return_type: TVoid,
          local_types: [TInt32, TInt32, TGenericParam(0), TGenericParam(0)],
          max_stack: 6,
          code: sort_code,
          eh_clauses: sort_eh,
        },
      ],
    })
  }

  // ------------------------------------------------------------------
  // Bench.GenericUtil: generic methods BoxRoundTrip<T>(T) & MakePair<K,V>(K,V)
  // ------------------------------------------------------------------
  let t_gutil = TClass("Bench.GenericUtil", [])
  {
    let box_rt = IlBuilder::new()
    box_rt.emit(LdArg(0))
    box_rt.emit(Box(TMethodGenericParam(0)))
    box_rt.emit(UnboxAny(TMethodGenericParam(0)))
    box_rt.emit(Ret)
    let (brt_code, brt_eh) = box_rt.build()

    let mk_pair = IlBuilder::new()
    let t_p_m = TValueType("Bench.Pair`2", [TMethodGenericParam(0), TMethodGenericParam(1)])
    mk_pair.emit(LdArg(0))
    mk_pair.emit(LdArg(1))
    mk_pair.emit(NewObj(mref(t_p_m, ".ctor")))
    mk_pair.emit(Ret)
    let (mp_code, mp_eh) = mk_pair.build()

    meta.define_type({
      name: "Bench.GenericUtil",
      is_value_type: false,
      is_ref_struct: false,
      is_interface: false,
      generic_param_count: 0,
      base_type: Some(t_obj),
      interfaces: [],
      fields: [],
      methods: [
        {
          name: "BoxRoundTrip",
          generic_param_count: 1,
          is_static: true,
          is_virtual: false,
          is_abstract: false,
          param_types: [TMethodGenericParam(0)],
          return_type: TMethodGenericParam(0),
          local_types: [],
          max_stack: 4,
          code: brt_code,
          eh_clauses: brt_eh,
        },
        {
          name: "MakePair",
          generic_param_count: 2,
          is_static: true,
          is_virtual: false,
          is_abstract: false,
          param_types: [TMethodGenericParam(0), TMethodGenericParam(1)],
          return_type: t_p_m,
          local_types: [],
          max_stack: 4,
          code: mp_code,
          eh_clauses: mp_eh,
        },
      ],
    })
  }

  // ------------------------------------------------------------------
  // System.Span`1<T> (ref struct!)
  // ------------------------------------------------------------------
  let t_span_open = TValueType("System.Span`1", [TGenericParam(0)])
  {
    let ctor = IlBuilder::new()
    let l_bad = ctor.new_label()
    let l_ok = ctor.new_label()
    // Check offset >= 0, length >= 0, offset + length <= arr.Length
    ctor.emit(LdArg(2))
    ctor.emit(LdcI4(0))
    ctor.blt(l_bad)
    ctor.emit(LdArg(3))
    ctor.emit(LdcI4(0))
    ctor.blt(l_bad)
    ctor.emit(LdArg(2))
    ctor.emit(LdArg(3))
    ctor.emit(Add)
    ctor.emit(LdArg(1))
    ctor.emit(LdLen)
    ctor.bgt(l_bad)
    ctor.br(l_ok)

    ctor.bind(l_bad)
    ctor.emit(NewObj(mref(t_aoor, ".ctor")))
    ctor.emit(Throw)

    ctor.bind(l_ok)
    ctor.emit(LdArg(0))
    ctor.emit(LdArg(1))
    ctor.emit(StFld(fref(t_span_open, "_arr")))
    ctor.emit(LdArg(0))
    ctor.emit(LdArg(2))
    ctor.emit(StFld(fref(t_span_open, "_offset")))
    ctor.emit(LdArg(0))
    ctor.emit(LdArg(3))
    ctor.emit(StFld(fref(t_span_open, "_length")))
    ctor.emit(Ret)
    let (c_code, c_eh) = ctor.build()

    let get_len = IlBuilder::new()
    get_len.emit(LdArg(0))
    get_len.emit(LdFld(fref(t_span_open, "_length")))
    get_len.emit(Ret)
    let (gl_code, gl_eh) = get_len.build()

    let get_item = IlBuilder::new()
    let lgi_bad = get_item.new_label()
    let lgi_ok = get_item.new_label()
    get_item.emit(LdArg(1))
    get_item.emit(LdcI4(0))
    get_item.blt(lgi_bad)
    get_item.emit(LdArg(1))
    get_item.emit(LdArg(0))
    get_item.emit(LdFld(fref(t_span_open, "_length")))
    get_item.blt(lgi_ok)
    get_item.bind(lgi_bad)
    get_item.emit(NewObj(mref(t_ioor, ".ctor")))
    get_item.emit(Throw)
    get_item.bind(lgi_ok)
    get_item.emit(LdArg(0))
    get_item.emit(LdFld(fref(t_span_open, "_arr")))
    get_item.emit(LdArg(0))
    get_item.emit(LdFld(fref(t_span_open, "_offset")))
    get_item.emit(LdArg(1))
    get_item.emit(Add)
    get_item.emit(LdElem(TGenericParam(0)))
    get_item.emit(Ret)
    let (gi_code, gi_eh) = get_item.build()

    let set_item = IlBuilder::new()
    let lsi_bad = set_item.new_label()
    let lsi_ok = set_item.new_label()
    set_item.emit(LdArg(1))
    set_item.emit(LdcI4(0))
    set_item.blt(lsi_bad)
    set_item.emit(LdArg(1))
    set_item.emit(LdArg(0))
    set_item.emit(LdFld(fref(t_span_open, "_length")))
    set_item.blt(lsi_ok)
    set_item.bind(lsi_bad)
    set_item.emit(NewObj(mref(t_ioor, ".ctor")))
    set_item.emit(Throw)
    set_item.bind(lsi_ok)
    set_item.emit(LdArg(0))
    set_item.emit(LdFld(fref(t_span_open, "_arr")))
    set_item.emit(LdArg(0))
    set_item.emit(LdFld(fref(t_span_open, "_offset")))
    set_item.emit(LdArg(1))
    set_item.emit(Add)
    set_item.emit(LdArg(2))
    set_item.emit(StElem(TGenericParam(0)))
    set_item.emit(Ret)
    let (si_code, si_eh) = set_item.build()

    let slice = IlBuilder::new()
    let lsl_bad = slice.new_label()
    let lsl_ok = slice.new_label()
    slice.emit(LdArg(1))
    slice.emit(LdcI4(0))
    slice.blt(lsl_bad)
    slice.emit(LdArg(2))
    slice.emit(LdcI4(0))
    slice.blt(lsl_bad)
    slice.emit(LdArg(1))
    slice.emit(LdArg(2))
    slice.emit(Add)
    slice.emit(LdArg(0))
    slice.emit(LdFld(fref(t_span_open, "_length")))
    slice.bgt(lsl_bad)
    slice.br(lsl_ok)
    slice.bind(lsl_bad)
    slice.emit(NewObj(mref(t_aoor, ".ctor")))
    slice.emit(Throw)
    slice.bind(lsl_ok)
    slice.emit(LdArg(0))
    slice.emit(LdFld(fref(t_span_open, "_arr")))
    slice.emit(LdArg(0))
    slice.emit(LdFld(fref(t_span_open, "_offset")))
    slice.emit(LdArg(1))
    slice.emit(Add)
    slice.emit(LdArg(2))
    slice.emit(NewObj(mref(t_span_open, ".ctor")))
    slice.emit(Ret)
    let (sl_code, sl_eh) = slice.build()

    meta.define_type({
      name: "System.Span`1",
      is_value_type: true,
      is_ref_struct: true,
      is_interface: false,
      generic_param_count: 1,
      base_type: Some(t_obj),
      interfaces: [],
      fields: [
        { name: "_arr", field_type: TArray(TGenericParam(0)), is_static: false },
        { name: "_offset", field_type: TInt32, is_static: false },
        { name: "_length", field_type: TInt32, is_static: false },
      ],
      methods: [
        {
          name: ".ctor",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [TArray(TGenericParam(0)), TInt32, TInt32],
          return_type: TVoid,
          local_types: [],
          max_stack: 6,
          code: c_code,
          eh_clauses: c_eh,
        },
        {
          name: "get_Length",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TInt32,
          local_types: [],
          max_stack: 2,
          code: gl_code,
          eh_clauses: gl_eh,
        },
        {
          name: "get_Item",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [TInt32],
          return_type: TGenericParam(0),
          local_types: [],
          max_stack: 6,
          code: gi_code,
          eh_clauses: gi_eh,
        },
        {
          name: "set_Item",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [TInt32, TGenericParam(0)],
          return_type: TVoid,
          local_types: [],
          max_stack: 6,
          code: si_code,
          eh_clauses: si_eh,
        },
        {
          name: "Slice",
          generic_param_count: 0,
          is_static: false,
          is_virtual: false,
          is_abstract: false,
          param_types: [TInt32, TInt32],
          return_type: t_span_open,
          local_types: [],
          max_stack: 6,
          code: sl_code,
          eh_clauses: sl_eh,
        },
      ],
    })
  }

  // ------------------------------------------------------------------
  // Bench.SpanParser: sliding-window Span<int32> parser + OOB catch
  // ------------------------------------------------------------------
  let t_span_i32 = TValueType("System.Span`1", [TInt32])
  let t_span_parser = TClass("Bench.SpanParser", [])
  {
    // ParseAndChecksum() -> int64
    // locals: 0=buf(i32[]), 1=i(i32), 2=root_span(Span<i32>), 3=win(Span<i32>),
    //         4=payload(Span<i32>), 5=k(i32), 6=s1(i32), 7=s2(i32), 8=acc(i64)
    let b = IlBuilder::new()
    let l_fill = b.new_label()
    let l_fill_done = b.new_label()
    let l_win = b.new_label()
    let l_win_done = b.new_label()
    let l_inner = b.new_label()
    let l_inner_done = b.new_label()
    let l_try_oob = b.new_label()
    let l_try_oob_end = b.new_label()
    let l_catch_oob = b.new_label()
    let l_catch_oob_end = b.new_label()
    let l_after_oob = b.new_label()

    b.emit(LdcI4(256))
    b.emit(NewArr(TInt32))
    b.emit(StLoc(0))
    b.emit(LdcI4(0))
    b.emit(StLoc(1))

    b.bind(l_fill)
    b.emit(LdLoc(1))
    b.emit(LdcI4(256))
    b.emit(Clt)
    b.brfalse(l_fill_done)
    b.emit(LdLoc(0))
    b.emit(LdLoc(1))
    b.emit(LdLoc(1))
    b.emit(LdcI4(37))
    b.emit(Mul)
    b.emit(LdcI4(13))
    b.emit(Add)
    b.emit(LdcI4(251))
    b.emit(Rem)
    b.emit(StElem(TInt32))
    b.emit(LdLoc(1))
    b.emit(LdcI4(1))
    b.emit(Add)
    b.emit(StLoc(1))
    b.br(l_fill)

    b.bind(l_fill_done)
    // root_span = new Span<int32>(buf, 0, 256)
    b.emit(LdLoc(0))
    b.emit(LdcI4(0))
    b.emit(LdcI4(256))
    b.emit(NewObj(mref(t_span_i32, ".ctor")))
    b.emit(StLoc(2))
    // Mutate one element through root_span.set_Item(4, 999)
    b.emit(LdLoc(2))
    b.emit(LdcI4(4))
    b.emit(LdcI4(999))
    b.emit(Call(mref(t_span_i32, "set_Item")))

    b.emit(LdcI8(0L))
    b.emit(StLoc(8))
    b.emit(LdcI4(0))
    b.emit(StLoc(1))

    // Sliding window step 8, width 16 across 256 elements
    b.bind(l_win)
    b.emit(LdLoc(1))
    b.emit(LdcI4(240))
    b.bgt(l_win_done)
    // win = root_span.Slice(i, 16)
    b.emit(LdLoc(2))
    b.emit(LdLoc(1))
    b.emit(LdcI4(16))
    b.emit(Call(mref(t_span_i32, "Slice")))
    b.emit(StLoc(3))
    // payload = win.Slice(2, 12)
    b.emit(LdLoc(3))
    b.emit(LdcI4(2))
    b.emit(LdcI4(12))
    b.emit(Call(mref(t_span_i32, "Slice")))
    b.emit(StLoc(4))

    b.emit(LdcI4(1))
    b.emit(StLoc(6))
    b.emit(LdcI4(0))
    b.emit(StLoc(7))
    b.emit(LdcI4(0))
    b.emit(StLoc(5))

    b.bind(l_inner)
    b.emit(LdLoc(5))
    b.emit(LdLoc(4))
    b.emit(Call(mref(t_span_i32, "get_Length")))
    b.emit(Clt)
    b.brfalse(l_inner_done)
    // s1 = (s1 + payload[k]) % 65521; s2 = (s2 + s1) % 65521
    b.emit(LdLoc(6))
    b.emit(LdLoc(4))
    b.emit(LdLoc(5))
    b.emit(Call(mref(t_span_i32, "get_Item")))
    b.emit(Add)
    b.emit(LdcI4(65521))
    b.emit(Rem)
    b.emit(StLoc(6))
    b.emit(LdLoc(7))
    b.emit(LdLoc(6))
    b.emit(Add)
    b.emit(LdcI4(65521))
    b.emit(Rem)
    b.emit(StLoc(7))
    b.emit(LdLoc(5))
    b.emit(LdcI4(1))
    b.emit(Add)
    b.emit(StLoc(5))
    b.br(l_inner)

    b.bind(l_inner_done)
    // acc = (acc * 33) ^ (((s2 << 16) | s1) ^ ((s2 >> 4) & 0xFF))
    b.emit(LdLoc(8))
    b.emit(LdcI8(33L))
    b.emit(Mul)
    b.emit(LdLoc(7))
    b.emit(LdcI4(16))
    b.emit(Shl)
    b.emit(LdLoc(6))
    b.emit(Or)
    b.emit(LdLoc(7))
    b.emit(LdcI4(4))
    b.emit(Shr)
    b.emit(LdcI4(255))
    b.emit(And)
    b.emit(Xor)
    b.emit(ConvI8)
    b.emit(Xor)
    b.emit(StLoc(8))

    b.emit(LdLoc(1))
    b.emit(LdcI4(8))
    b.emit(Add)
    b.emit(StLoc(1))
    b.br(l_win)

    b.bind(l_win_done)
    // Intentional OOB Span.Slice(250, 16) inside try/catch(ArgumentOutOfRangeException)
    b.bind(l_try_oob)
    b.emit(LdLoc(2))
    b.emit(LdcI4(250))
    b.emit(LdcI4(16))
    b.emit(Call(mref(t_span_i32, "Slice")))
    b.emit(Pop)
    b.leave(l_after_oob)
    b.bind(l_try_oob_end)

    b.bind(l_catch_oob)
    b.emit(Pop)
    b.emit(LdLoc(8))
    b.emit(LdcI8(0x13579L))
    b.emit(Add)
    b.emit(StLoc(8))
    b.leave(l_after_oob)
    b.bind(l_catch_oob_end)

    b.bind(l_after_oob)
    b.emit(LdLoc(8))
    b.emit(Ret)

    b.add_catch(t_aoor, l_try_oob, l_try_oob_end, l_catch_oob, l_catch_oob_end)
    let (code, eh) = b.build()

    meta.define_type({
      name: "Bench.SpanParser",
      is_value_type: false,
      is_ref_struct: false,
      is_interface: false,
      generic_param_count: 0,
      base_type: Some(t_obj),
      interfaces: [],
      fields: [],
      methods: [
        {
          name: "ParseAndChecksum",
          generic_param_count: 0,
          is_static: true,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TInt64,
          local_types: [
            TArray(TInt32),
            TInt32,
            t_span_i32,
            t_span_i32,
            t_span_i32,
            TInt32,
            TInt32,
            TInt32,
            TInt64,
          ],
          max_stack: 8,
          code,
          eh_clauses: eh,
        },
      ],
    })
  }

  // ------------------------------------------------------------------
  // Bench.ResourceTracker: nested try / catch / finally / Leave / Rethrow
  // ------------------------------------------------------------------
  let t_res = TClass("Bench.ResourceTracker", [])
  {
    let acq = IlBuilder::new()
    acq.emit(LdSFld(fref(t_res, "ActiveHandles")))
    acq.emit(LdcI4(1))
    acq.emit(Add)
    acq.emit(StSFld(fref(t_res, "ActiveHandles")))
    acq.emit(Ret)
    let (acq_code, acq_eh) = acq.build()

    let rel = IlBuilder::new()
    rel.emit(LdSFld(fref(t_res, "ActiveHandles")))
    rel.emit(LdcI4(1))
    rel.emit(Sub)
    rel.emit(StSFld(fref(t_res, "ActiveHandles")))
    rel.emit(LdSFld(fref(t_res, "CleanupLog")))
    rel.emit(LdcI8(31L))
    rel.emit(Mul)
    rel.emit(LdArg(0))
    rel.emit(ConvI8)
    rel.emit(Add)
    rel.emit(StSFld(fref(t_res, "CleanupLog")))
    rel.emit(Ret)
    let (rel_code, rel_eh) = rel.build()

    // InnerWork(int32 mode):
    // Acquire(); try { if mode == 1 throw AppException; CleanupLog += 7; leave } finally { Release(10) }
    let inner = IlBuilder::new()
    let li_t0 = inner.new_label()
    let li_t1 = inner.new_label()
    let li_norm = inner.new_label()
    let li_f0 = inner.new_label()
    let li_f1 = inner.new_label()
    let li_done = inner.new_label()

    inner.emit(Call(mref(t_res, "Acquire")))
    inner.bind(li_t0)
    inner.emit(LdArg(0))
    inner.emit(LdcI4(1))
    inner.emit(Ceq)
    inner.brfalse(li_norm)
    inner.emit(NewObj(mref(t_appex, ".ctor")))
    inner.emit(Throw)
    inner.bind(li_norm)
    inner.emit(LdSFld(fref(t_res, "CleanupLog")))
    inner.emit(LdcI8(7L))
    inner.emit(Add)
    inner.emit(StSFld(fref(t_res, "CleanupLog")))
    inner.leave(li_done)
    inner.bind(li_t1)

    inner.bind(li_f0)
    inner.emit(LdcI4(10))
    inner.emit(Call(mref(t_res, "Release")))
    inner.emit(EndFinally)
    inner.bind(li_f1)

    inner.bind(li_done)
    inner.emit(Ret)
    inner.add_finally(li_t0, li_t1, li_f0, li_f1)
    let (in_code, in_eh) = inner.build()

    // MiddleWork(int32 mode):
    // Acquire(); try { try { InnerWork(mode); leave } catch(AppException) { CleanupLog += 1000; rethrow } leave } finally { Release(20) }
    let mid = IlBuilder::new()
    let lm_outer_t0 = mid.new_label()
    let lm_outer_t1 = mid.new_label()
    let lm_inner_t0 = mid.new_label()
    let lm_inner_t1 = mid.new_label()
    let lm_catch0 = mid.new_label()
    let lm_catch1 = mid.new_label()
    let lm_fin0 = mid.new_label()
    let lm_fin1 = mid.new_label()
    let lm_done = mid.new_label()

    mid.emit(Call(mref(t_res, "Acquire")))
    mid.bind(lm_outer_t0)
    mid.bind(lm_inner_t0)
    mid.emit(LdArg(0))
    mid.emit(Call(mref(t_res, "InnerWork")))
    mid.leave(lm_done)
    mid.bind(lm_inner_t1)

    mid.bind(lm_catch0)
    mid.emit(Pop)
    mid.emit(LdSFld(fref(t_res, "CleanupLog")))
    mid.emit(LdcI8(1000L))
    mid.emit(Add)
    mid.emit(StSFld(fref(t_res, "CleanupLog")))
    mid.emit(Rethrow)
    mid.bind(lm_catch1)
    mid.bind(lm_outer_t1)

    mid.bind(lm_fin0)
    mid.emit(LdcI4(20))
    mid.emit(Call(mref(t_res, "Release")))
    mid.emit(EndFinally)
    mid.bind(lm_fin1)

    mid.bind(lm_done)
    mid.emit(Ret)
    mid.add_catch(t_appex, lm_inner_t0, lm_inner_t1, lm_catch0, lm_catch1)
    mid.add_finally(lm_outer_t0, lm_outer_t1, lm_fin0, lm_fin1)
    let (mid_code, mid_eh) = mid.build()

    // RunEhSuite() -> int64
    let run_eh = IlBuilder::new()
    let le_t0 = run_eh.new_label()
    let le_t1 = run_eh.new_label()
    let le_c0 = run_eh.new_label()
    let le_c1 = run_eh.new_label()
    let le_f0 = run_eh.new_label()
    let le_f1 = run_eh.new_label()
    let le_outer0 = run_eh.new_label()
    let le_outer1 = run_eh.new_label()
    let le_after1 = run_eh.new_label()

    let lc_t0 = run_eh.new_label()
    let lc_t1 = run_eh.new_label()
    let lc_c0 = run_eh.new_label()
    let lc_c1 = run_eh.new_label()
    let lc_after = run_eh.new_label()

    let ld_t0 = run_eh.new_label()
    let ld_t1 = run_eh.new_label()
    let ld_c0 = run_eh.new_label()
    let ld_c1 = run_eh.new_label()
    let ld_after = run_eh.new_label()

    // Reset statics
    run_eh.emit(LdcI4(0))
    run_eh.emit(StSFld(fref(t_res, "ActiveHandles")))
    run_eh.emit(LdcI8(0L))
    run_eh.emit(StSFld(fref(t_res, "CleanupLog")))

    // 1. Normal path through nested finally blocks
    run_eh.emit(LdcI4(0))
    run_eh.emit(Call(mref(t_res, "MiddleWork")))

    // 2. Exception + Rethrow + outer catch + outer finally
    run_eh.bind(le_outer0)
    run_eh.bind(le_t0)
    run_eh.emit(LdcI4(1))
    run_eh.emit(Call(mref(t_res, "MiddleWork")))
    run_eh.leave(le_after1)
    run_eh.bind(le_t1)

    run_eh.bind(le_c0)
    run_eh.emit(Pop)
    run_eh.emit(LdSFld(fref(t_res, "CleanupLog")))
    run_eh.emit(LdcI8(5000L))
    run_eh.emit(Add)
    run_eh.emit(StSFld(fref(t_res, "CleanupLog")))
    run_eh.leave(le_after1)
    run_eh.bind(le_c1)
    run_eh.bind(le_outer1)

    run_eh.bind(le_f0)
    run_eh.emit(LdcI4(30))
    run_eh.emit(Call(mref(t_res, "Release")))
    run_eh.emit(EndFinally)
    run_eh.bind(le_f1)

    run_eh.bind(le_after1)
    // Wait: MiddleWork(1) acquired 2 handles and released 2 handles; outer Release(30) decrements by 1,
    // so acquire 1 handle before entering outer try/finally to keep ActiveHandles balanced!
    // Let's insert Acquire() right before le_outer0 below by rebuilding cleanly or adding Acquire before le_outer0:
    // Actually we can just emit Acquire() before le_outer0 -> let's do that cleanly!

    // 3. InvalidCastException test: Box(42i32) -> UnboxAny(i64)
    run_eh.bind(lc_t0)
    run_eh.emit(LdcI4(42))
    run_eh.emit(Box(TInt32))
    run_eh.emit(UnboxAny(TInt64))
    run_eh.emit(Pop)
    run_eh.leave(lc_after)
    run_eh.bind(lc_t1)

    run_eh.bind(lc_c0)
    run_eh.emit(Pop)
    run_eh.emit(LdSFld(fref(t_res, "CleanupLog")))
    run_eh.emit(LdcI8(77L))
    run_eh.emit(Add)
    run_eh.emit(StSFld(fref(t_res, "CleanupLog")))
    run_eh.leave(lc_after)
    run_eh.bind(lc_c1)

    // 4. DivideByZeroException + NullReferenceException test
    run_eh.bind(lc_after)
    run_eh.bind(ld_t0)
    run_eh.emit(LdcI4(100))
    run_eh.emit(LdcI4(0))
    run_eh.emit(Div)
    run_eh.emit(Pop)
    run_eh.leave(ld_after)
    run_eh.bind(ld_t1)

    run_eh.bind(ld_c0)
    run_eh.emit(Pop)
    run_eh.emit(LdSFld(fref(t_res, "CleanupLog")))
    run_eh.emit(LdcI8(99L))
    run_eh.emit(Add)
    run_eh.emit(StSFld(fref(t_res, "CleanupLog")))
    run_eh.leave(ld_after)
    run_eh.bind(ld_c1)

    run_eh.bind(ld_after)
    run_eh.emit(LdSFld(fref(t_res, "CleanupLog")))
    run_eh.emit(Ret)

    // Rebuild run_eh with Acquire() right before le_outer0 so ActiveHandles balances to 0!
    let run_eh2 = IlBuilder::new()
    let r2_le_t0 = run_eh2.new_label()
    let r2_le_t1 = run_eh2.new_label()
    let r2_le_c0 = run_eh2.new_label()
    let r2_le_c1 = run_eh2.new_label()
    let r2_le_f0 = run_eh2.new_label()
    let r2_le_f1 = run_eh2.new_label()
    let r2_le_outer0 = run_eh2.new_label()
    let r2_le_outer1 = run_eh2.new_label()
    let r2_le_after1 = run_eh2.new_label()
    let r2_lc_t0 = run_eh2.new_label()
    let r2_lc_t1 = run_eh2.new_label()
    let r2_lc_c0 = run_eh2.new_label()
    let r2_lc_c1 = run_eh2.new_label()
    let r2_lc_after = run_eh2.new_label()
    let r2_ld_t0 = run_eh2.new_label()
    let r2_ld_t1 = run_eh2.new_label()
    let r2_ld_c0 = run_eh2.new_label()
    let r2_ld_c1 = run_eh2.new_label()
    let r2_ld_after = run_eh2.new_label()

    run_eh2.emit(LdcI4(0))
    run_eh2.emit(StSFld(fref(t_res, "ActiveHandles")))
    run_eh2.emit(LdcI8(0L))
    run_eh2.emit(StSFld(fref(t_res, "CleanupLog")))
    run_eh2.emit(LdcI4(0))
    run_eh2.emit(Call(mref(t_res, "MiddleWork")))

    run_eh2.emit(Call(mref(t_res, "Acquire")))
    run_eh2.bind(r2_le_outer0)
    run_eh2.bind(r2_le_t0)
    run_eh2.emit(LdcI4(1))
    run_eh2.emit(Call(mref(t_res, "MiddleWork")))
    run_eh2.leave(r2_le_after1)
    run_eh2.bind(r2_le_t1)

    run_eh2.bind(r2_le_c0)
    run_eh2.emit(Pop)
    run_eh2.emit(LdSFld(fref(t_res, "CleanupLog")))
    run_eh2.emit(LdcI8(5000L))
    run_eh2.emit(Add)
    run_eh2.emit(StSFld(fref(t_res, "CleanupLog")))
    run_eh2.leave(r2_le_after1)
    run_eh2.bind(r2_le_c1)
    run_eh2.bind(r2_le_outer1)

    run_eh2.bind(r2_le_f0)
    run_eh2.emit(LdcI4(30))
    run_eh2.emit(Call(mref(t_res, "Release")))
    run_eh2.emit(EndFinally)
    run_eh2.bind(r2_le_f1)

    run_eh2.bind(r2_le_after1)
    run_eh2.bind(r2_lc_t0)
    run_eh2.emit(LdcI4(42))
    run_eh2.emit(Box(TInt32))
    run_eh2.emit(UnboxAny(TInt64))
    run_eh2.emit(Pop)
    run_eh2.leave(r2_lc_after)
    run_eh2.bind(r2_lc_t1)

    run_eh2.bind(r2_lc_c0)
    run_eh2.emit(Pop)
    run_eh2.emit(LdSFld(fref(t_res, "CleanupLog")))
    run_eh2.emit(LdcI8(77L))
    run_eh2.emit(Add)
    run_eh2.emit(StSFld(fref(t_res, "CleanupLog")))
    run_eh2.leave(r2_lc_after)
    run_eh2.bind(r2_lc_c1)

    run_eh2.bind(r2_lc_after)
    run_eh2.bind(r2_ld_t0)
    run_eh2.emit(LdcI4(100))
    run_eh2.emit(LdcI4(0))
    run_eh2.emit(Div)
    run_eh2.emit(Pop)
    run_eh2.leave(r2_ld_after)
    run_eh2.bind(r2_ld_t1)

    run_eh2.bind(r2_ld_c0)
    run_eh2.emit(Pop)
    run_eh2.emit(LdSFld(fref(t_res, "CleanupLog")))
    run_eh2.emit(LdcI8(99L))
    run_eh2.emit(Add)
    run_eh2.emit(StSFld(fref(t_res, "CleanupLog")))
    run_eh2.leave(r2_ld_after)
    run_eh2.bind(r2_ld_c1)

    run_eh2.bind(r2_ld_after)
    run_eh2.emit(LdSFld(fref(t_res, "CleanupLog")))
    run_eh2.emit(Ret)

    run_eh2.add_catch(t_appex, r2_le_t0, r2_le_t1, r2_le_c0, r2_le_c1)
    run_eh2.add_finally(r2_le_outer0, r2_le_outer1, r2_le_f0, r2_le_f1)
    run_eh2.add_catch(t_icast, r2_lc_t0, r2_lc_t1, r2_lc_c0, r2_lc_c1)
    run_eh2.add_catch(t_div0, r2_ld_t0, r2_ld_t1, r2_ld_c0, r2_ld_c1)
    let (eh2_code, eh2_eh) = run_eh2.build()
    let _ = (run_eh, le_t0, le_t1, le_c0, le_c1, le_f0, le_f1, le_outer0, le_outer1, le_after1, lc_t0, lc_t1, lc_c0, lc_c1, lc_after, ld_t0, ld_t1, ld_c0, ld_c1, ld_after)

    meta.define_type({
      name: "Bench.ResourceTracker",
      is_value_type: false,
      is_ref_struct: false,
      is_interface: false,
      generic_param_count: 0,
      base_type: Some(t_obj),
      interfaces: [],
      fields: [
        { name: "ActiveHandles", field_type: TInt32, is_static: true },
        { name: "CleanupLog", field_type: TInt64, is_static: true },
      ],
      methods: [
        {
          name: "Acquire",
          generic_param_count: 0,
          is_static: true,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TVoid,
          local_types: [],
          max_stack: 4,
          code: acq_code,
          eh_clauses: acq_eh,
        },
        {
          name: "Release",
          generic_param_count: 0,
          is_static: true,
          is_virtual: false,
          is_abstract: false,
          param_types: [TInt32],
          return_type: TVoid,
          local_types: [],
          max_stack: 4,
          code: rel_code,
          eh_clauses: rel_eh,
        },
        {
          name: "InnerWork",
          generic_param_count: 0,
          is_static: true,
          is_virtual: false,
          is_abstract: false,
          param_types: [TInt32],
          return_type: TVoid,
          local_types: [],
          max_stack: 4,
          code: in_code,
          eh_clauses: in_eh,
        },
        {
          name: "MiddleWork",
          generic_param_count: 0,
          is_static: true,
          is_virtual: false,
          is_abstract: false,
          param_types: [TInt32],
          return_type: TVoid,
          local_types: [],
          max_stack: 4,
          code: mid_code,
          eh_clauses: mid_eh,
        },
        {
          name: "RunEhSuite",
          generic_param_count: 0,
          is_static: true,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TInt64,
          local_types: [],
          max_stack: 4,
          code: eh2_code,
          eh_clauses: eh2_eh,
        },
      ],
    })
  }

  // ------------------------------------------------------------------
  // Bench.Driver: orchestrates generics, boxing, Span<T>, and EH suites
  // ------------------------------------------------------------------
  let t_list_pair = TClass("Bench.List`1", [t_pair_i32_i64])
  let t_list_i32 = TClass("Bench.List`1", [TInt32])
  let t_cmp = TClass("Bench.PairKeyComparer", [])
  {
    // RunAll() -> int64
    // locals: 0=list_pair, 1=i(i32), 2=list_i32, 3=acc(i64), 4=pair, 5=boxed_arr(Object[])
    let d = IlBuilder::new()
    let ld_fill = d.new_label()
    let ld_fill_done = d.new_label()
    let ld_sum = d.new_label()
    let ld_sum_done = d.new_label()
    let ld_null_t0 = d.new_label()
    let ld_null_t1 = d.new_label()
    let ld_null_c0 = d.new_label()
    let ld_null_c1 = d.new_label()
    let ld_null_after = d.new_label()

    // Instantiate List<Pair<int32, int64>> and List<int32>
    d.emit(NewObj(mref(t_list_pair, ".ctor")))
    d.emit(StLoc(0))
    d.emit(NewObj(mref(t_list_i32, ".ctor")))
    d.emit(StLoc(2))

    // Insert 40 pseudo-random pairs using GenericUtil.MakePair<int32, int64>
    d.emit(LdcI4(0))
    d.emit(StLoc(1))
    d.bind(ld_fill)
    d.emit(LdLoc(1))
    d.emit(LdcI4(40))
    d.emit(Clt)
    d.brfalse(ld_fill_done)

    // list_pair.Add(GenericUtil.MakePair<int32,int64>((i * 29 + 7) % 97, (i * 101 + 3).conv_i8))
    d.emit(LdLoc(0))
    d.emit(LdLoc(1))
    d.emit(LdcI4(29))
    d.emit(Mul)
    d.emit(LdcI4(7))
    d.emit(Add)
    d.emit(LdcI4(97))
    d.emit(Rem)
    d.emit(LdLoc(1))
    d.emit(LdcI4(101))
    d.emit(Mul)
    d.emit(LdcI4(3))
    d.emit(Add)
    d.emit(ConvI8)
    d.emit(Call(mref(t_gutil, "MakePair", method_args=[TInt32, TInt64])))
    d.emit(Call(mref(t_list_pair, "Add")))

    // list_i32.Add(GenericUtil.BoxRoundTrip<int32>(i * 13))
    d.emit(LdLoc(2))
    d.emit(LdLoc(1))
    d.emit(LdcI4(13))
    d.emit(Mul)
    d.emit(Call(mref(t_gutil, "BoxRoundTrip", method_args=[TInt32])))
    d.emit(Call(mref(t_list_i32, "Add")))

    d.emit(LdLoc(1))
    d.emit(LdcI4(1))
    d.emit(Add)
    d.emit(StLoc(1))
    d.br(ld_fill)

    d.bind(ld_fill_done)
    // Sort list_pair using PairKeyComparer via interface CallVirt!
    d.emit(LdLoc(0))
    d.emit(NewObj(mref(t_cmp, ".ctor")))
    d.emit(CallVirt(mref(t_list_pair, "Sort")))

    // Sum sorted pairs + box/unbox roundtrip + IsInst check
    d.emit(LdcI8(0L))
    d.emit(StLoc(3))
    d.emit(LdcI4(2))
    d.emit(NewArr(t_obj))
    d.emit(StLoc(5))
    d.emit(LdcI4(0))
    d.emit(StLoc(1))

    d.bind(ld_sum)
    d.emit(LdLoc(1))
    d.emit(LdLoc(0))
    d.emit(Call(mref(t_list_pair, "Count")))
    d.emit(Clt)
    d.brfalse(ld_sum_done)

    // pair = GenericUtil.BoxRoundTrip<Pair<i32,i64>>(list_pair.Get(i))
    d.emit(LdLoc(0))
    d.emit(LdLoc(1))
    d.emit(Call(mref(t_list_pair, "Get")))
    d.emit(Call(mref(t_gutil, "BoxRoundTrip", method_args=[t_pair_i32_i64])))
    d.emit(StLoc(4))

    // Store boxed pair and boxed int32 into Object[2], read back and unbox!
    d.emit(LdLoc(5))
    d.emit(LdcI4(0))
    d.emit(LdLoc(4))
    d.emit(Box(t_pair_i32_i64))
    d.emit(StElem(t_obj))
    d.emit(LdLoc(5))
    d.emit(LdcI4(1))
    d.emit(LdLoc(2))
    d.emit(LdLoc(1))
    d.emit(Call(mref(t_list_i32, "Get")))
    d.emit(Box(TInt32))
    d.emit(StElem(t_obj))

    // Unbox back from Object[] into Pair and int32, update acc
    d.emit(LdLoc(5))
    d.emit(LdcI4(0))
    d.emit(LdElem(t_obj))
    d.emit(UnboxAny(t_pair_i32_i64))
    d.emit(StLoc(4))

    d.emit(LdLoc(3))
    d.emit(LdcI8(17L))
    d.emit(Mul)
    d.emit(LdLoc(4))
    d.emit(Call(mref(t_pair_i32_i64, "GetKey")))
    d.emit(ConvI8)
    d.emit(Add)
    d.emit(LdLoc(4))
    d.emit(Call(mref(t_pair_i32_i64, "GetVal")))
    d.emit(Add)
    d.emit(LdLoc(5))
    d.emit(LdcI4(1))
    d.emit(LdElem(t_obj))
    d.emit(UnboxAny(TInt32))
    d.emit(ConvI8)
    d.emit(Add)
    d.emit(StLoc(3))

    d.emit(LdLoc(1))
    d.emit(LdcI4(1))
    d.emit(Add)
    d.emit(StLoc(1))
    d.br(ld_sum)

    d.bind(ld_sum_done)
    // Exercise IsInst + BoxRoundTrip<bool> + Dup + NullReferenceException catch
    d.emit(LdcI4(1))
    d.emit(Call(mref(t_gutil, "BoxRoundTrip", method_args=[TBool])))
    d.emit(Dup)
    d.emit(Pop)
    d.brfalse(ld_null_after)

    d.emit(LdLoc(0))
    d.emit(IsInst(t_list_pair))
    d.emit(LdNull)
    d.emit(Ceq)
    d.brtrue(ld_null_after) // false, falls through to null check

    d.bind(ld_null_t0)
    d.emit(LdNull)
    d.emit(LdFld(fref(t_list_pair, "_count")))
    d.emit(Pop)
    d.leave(ld_null_after)
    d.bind(ld_null_t1)

    d.bind(ld_null_c0)
    d.emit(Pop)
    d.emit(LdLoc(3))
    d.emit(LdcI8(555L))
    d.emit(Add)
    d.emit(StLoc(3))
    d.leave(ld_null_after)
    d.bind(ld_null_c1)

    d.bind(ld_null_after)
    // Combine SpanParser.ParseAndChecksum() and ResourceTracker.RunEhSuite()
    d.emit(LdLoc(3))
    d.emit(Call(mref(t_span_parser, "ParseAndChecksum")))
    d.emit(Xor)
    d.emit(Call(mref(t_res, "RunEhSuite")))
    d.emit(Add)
    d.emit(Ret)

    d.add_catch(t_nref, ld_null_t0, ld_null_t1, ld_null_c0, ld_null_c1)
    let (d_code, d_eh) = d.build()

    meta.define_type({
      name: "Bench.Driver",
      is_value_type: false,
      is_ref_struct: false,
      is_interface: false,
      generic_param_count: 0,
      base_type: Some(t_obj),
      interfaces: [],
      fields: [],
      methods: [
        {
          name: "RunAll",
          generic_param_count: 0,
          is_static: true,
          is_virtual: false,
          is_abstract: false,
          param_types: [],
          return_type: TInt64,
          local_types: [
            t_list_pair,
            TInt32,
            t_list_i32,
            TInt64,
            t_pair_i32_i64,
            TArray(t_obj),
          ],
          max_stack: 8,
          code: d_code,
          eh_clauses: d_eh,
        },
      ],
    })
  }

  meta
}

/// Negative test snippets that MUST be rejected by the CIL static verifier
pub fn build_invalid_verifier_tests(meta : ClrMetadata) -> Array[InstantiatedMethod] {
  let t_span_i32 = TValueType("System.Span`1", [TInt32])
  let t_driver = TClass("Bench.Driver", [])
  let make_bad = fn(name : String, code : Array[IlOp], eh : Array[EhClause], locals : Array[ClrType]) -> InstantiatedMethod {
    let md : ClrMethodDef = {
      name,
      generic_param_count: 0,
      is_static: true,
      is_virtual: false,
      is_abstract: false,
      param_types: [],
      return_type: TVoid,
      local_types: locals,
      max_stack: 8,
      code,
      eh_clauses: eh,
    }
    {
      key: "Bad::" + name,
      sig_key: name + "()",
      owner_type: t_driver,
      def: md,
      class_args: [],
      method_args: [],
      concrete_params: [],
      concrete_ret: TVoid,
      concrete_locals: locals,
      concrete_code: code,
      concrete_eh: eh,
      vtable_slot: -1,
      verified: false,
    }
  }

  // 1. Attempting to Box a ref struct (Span<int32>)
  let bad_box = make_bad(
    "BadBoxSpan",
    [
      LdcI4(4),
      NewArr(TInt32),
      LdcI4(0),
      LdcI4(4),
      NewObj(mref(t_span_i32, ".ctor")),
      Box(t_span_i32),
      Pop,
      Ret,
    ],
    [],
    [],
  )

  // 2. Stack height mismatch across branch join
  let bad_stack = make_bad(
    "BadStackMerge",
    [
      LdcI4(1),
      BrFalse(4),
      LdcI4(10),
      Br(4),
      Ret, // pc 4: branch 1 arrives with stack [i32], branch 2 arrives with [] -> mismatch!
    ],
    [],
    [],
  )

  // 3. Rethrow outside catch handler
  let bad_rethrow = make_bad(
    "BadRethrow",
    [Rethrow],
    [],
    [],
  )

  let _ = meta
  [bad_box, bad_stack, bad_rethrow]
}
