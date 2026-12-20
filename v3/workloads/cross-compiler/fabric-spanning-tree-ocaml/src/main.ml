(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let head_weight = Array.make 257 0
let next_edge = Array.make 3073 0
let from_node = Array.make 3073 0
let to_node = Array.make 3073 0
let leader = Array.make 512 0
let size_group = Array.make 512 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let district = ref (0) in
    while (!district < 24) do
      let weight = ref (0) in
      while (!weight < 257) do
        head_weight.(!weight) <- 0;
        weight := (!weight + 1);
      done;
      let node_id = ref (0) in
      while (!node_id < 512) do
        leader.(!node_id) <- !node_id;
        size_group.(!node_id) <- 1;
        node_id := (!node_id + 1);
      done;
      let edge = ref (1) in
      while (!edge <= 3072) do
        let from_id = ref (((((!edge * 31) + ((!edge / 19) * 71)) + (!district * 43)) mod 512)) in
        let to_id = ref ((((!from_id + 1) + (((!edge * 173) + (!district * 13)) mod 511)) mod 512)) in
        weight := (1 + ((((!edge * 97) + ((!edge / 37) * 29)) + (!district * 137)) mod 256));
        if (!edge <= 512) then begin
          from_id := (!edge - 1);
          to_id := (!edge mod 512);
        end;
        from_node.(!edge) <- !from_id;
        to_node.(!edge) <- !to_id;
        next_edge.(!edge) <- head_weight.(!weight);
        head_weight.(!weight) <- !edge;
        edge := (!edge + 1);
      done;
      let connected = ref (0) in
      let total = ref (0) in
      weight := 1;
      while ((!weight < 257) && (!connected < 511)) do
        edge := head_weight.(!weight);
        while ((!edge > 0) && (!connected < 511)) do
          let a = ref (from_node.(!edge)) in
          let b = ref (to_node.(!edge)) in
          while (leader.(!a) <> !a) do
            let prior = ref (leader.(!a)) in
            leader.(!a) <- leader.(!prior);
            a := leader.(!a);
          done;
          while (leader.(!b) <> !b) do
            let prior = ref (leader.(!b)) in
            leader.(!b) <- leader.(!prior);
            b := leader.(!b);
          done;
          if (!a <> !b) then begin
            if (size_group.(!a) < size_group.(!b)) then begin
              let swap = ref (!a) in
              a := !b;
              b := !swap;
            end;
            leader.(!b) <- !a;
            size_group.(!a) <- (size_group.(!a) + size_group.(!b));
            connected := (!connected + 1);
            total := (!total + !weight);
          end;
          edge := next_edge.(!edge);
        done;
        weight := (!weight + 1);
      done;
      digest := (mix (!digest) (!total));
      digest := (mix (!digest) (!connected));
      district := (!district + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
