(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let weights = Array.make 128 0
let parent_node = Array.make 128 0
let left_child = Array.make 128 0
let right_child = Array.make 128 0
let active = Array.make 128 0
let path_bits = Array.make 64 0
let symbols = Array.make 1024 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let segment = ref (0) in
    while (!segment < 30) do
      let i = ref (0) in
      while (!i < 128) do
        active.(!i) <- 0;
        weights.(!i) <- 0;
        parent_node.(!i) <- 0;
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 1024) do
        let symbol = ref (((((!i * 71) + (!segment * 17)) + ((!i / 19) * 13)) mod 64)) in
        if ((!i mod 7) < 4) then begin
          symbol := ((((!i * 3) + (!segment * 11)) + ((!i / 13) * 17)) mod 19);
        end;
        symbols.(!i) <- !symbol;
        weights.(!symbol) <- (weights.(!symbol) + 1);
        active.(!symbol) <- 1;
        i := (!i + 1);
      done;
      let used = ref (64) in
      let creating = ref (1) in
      let root = ref (0) in
      while (!creating > 0) do
        let first = ref (128) in
        let second = ref (128) in
        let first_cost = ref (2048) in
        let second_cost = ref (2048) in
        i := 0;
        while (!i < !used) do
          if (active.(!i) = 1) then begin
            let cost = ref (weights.(!i)) in
            if (!cost < !first_cost) then begin
              second_cost := !first_cost;
              second := !first;
              first_cost := !cost;
              first := !i;
            end else if (!cost < !second_cost) then begin
              second_cost := !cost;
              second := !i;
            end;
          end;
          i := (!i + 1);
        done;
        if (!second = 128) then begin
          creating := 0;
          root := !first;
        end else begin
          weights.(!used) <- (!first_cost + !second_cost);
          parent_node.(!first) <- !used;
          parent_node.(!second) <- !used;
          left_child.(!used) <- !first;
          right_child.(!used) <- !second;
          active.(!first) <- 0;
          active.(!second) <- 0;
          active.(!used) <- 1;
          used := (!used + 1);
        end;
      done;
      let bit_count = ref (0) in
      i := 0;
      while (!i < 1024) do
        let symbol = ref (symbols.(!i)) in
        let depth = ref (0) in
        let node_id = ref (!symbol) in
        while (!node_id <> !root) do
          let parent = ref (parent_node.(!node_id)) in
          let branch = ref (0) in
          if (right_child.(!parent) = !node_id) then begin
            branch := 1;
          end;
          path_bits.(!depth) <- !branch;
          depth := (!depth + 1);
          node_id := !parent;
        done;
        bit_count := (!bit_count + !depth);
        node_id := !root;
        while (!depth > 0) do
          depth := (!depth - 1);
          if (path_bits.(!depth) = 0) then begin
            node_id := left_child.(!node_id);
          end else begin
            node_id := right_child.(!node_id);
          end;
        done;
        digest := (mix (!digest) (!node_id));
        i := (!i + 1);
      done;
      digest := (mix (!digest) (!bit_count));
      segment := (!segment + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
