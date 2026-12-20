(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let token_stream = Array.make 8192 0
let costs = Array.make 128 0
let leaves = Array.make 128 0
let multiplier = Array.make 128 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let plant = ref (0) in
    while (!plant < 30) do
      let used = ref (0) in
      let batch = ref (0) in
      while (!batch < 128) do
        let layers = ref ((1 + (((!batch * 37) + (!plant * 13)) mod 9))) in
        let level = ref (0) in
        while (!level < !layers) do
          let count = ref ((1 + ((((!batch * 7) + (!level * 17)) + (!plant * 13)) mod 3))) in
          token_stream.(!used) <- (1000 + !count);
          token_stream.((!used + 1)) <- (13 + ((((!batch * 19) + (!level * 31)) + (!plant * 43)) mod 113));
          used := (!used + 2);
          level := (!level + 1);
        done;
        level := !layers;
        while (!level > 0) do
          level := (!level - 1);
          token_stream.(!used) <- (21 + ((((!batch * 17) + (!level * 13)) + (!plant * 37)) mod 107));
          token_stream.((!used + 1)) <- 0;
          used := (!used + 2);
        done;
        batch := (!batch + 1);
      done;
      let pos = ref (0) in
      let depth = ref (0) in
      let most_nested = ref (0) in
      let total_cost = ref (0) in
      let total_leaves = ref (0) in
      while (!pos < !used) do
        let token = ref (token_stream.(!pos)) in
        if (!token >= 1000) then begin
          costs.(!depth) <- 0;
          leaves.(!depth) <- 0;
          multiplier.(!depth) <- (!token - 1000);
          depth := (!depth + 1);
          if (!depth > !most_nested) then begin
            most_nested := !depth;
          end;
        end else if (!token = 0) then begin
          depth := (!depth - 1);
          let product = ref ((costs.(!depth) * multiplier.(!depth))) in
          let count = ref ((leaves.(!depth) * multiplier.(!depth))) in
          if (!depth = 0) then begin
            total_cost := (!total_cost + !product);
            total_leaves := (!total_leaves + !count);
            digest := (mix (!digest) (!product));
            digest := (mix (!digest) (!count));
          end else begin
            costs.((!depth - 1)) <- (costs.((!depth - 1)) + !product);
            leaves.((!depth - 1)) <- (leaves.((!depth - 1)) + !count);
          end;
        end else begin
          costs.((!depth - 1)) <- (costs.((!depth - 1)) + !token);
          leaves.((!depth - 1)) <- (leaves.((!depth - 1)) + 1);
        end;
        pos := (!pos + 1);
      done;
      digest := (mix (!digest) ((!total_cost mod 16777213)));
      digest := (mix (!digest) (!total_leaves));
      digest := (mix (!digest) (!most_nested));
      plant := (!plant + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
