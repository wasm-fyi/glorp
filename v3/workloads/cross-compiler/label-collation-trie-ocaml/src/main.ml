(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let children = Array.make 131072 0
let counts = Array.make 8192 0
let letters = Array.make 15 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let depot = ref (0) in
    while (!depot < 12) do
      let pos = ref (0) in
      while (!pos < 131072) do
        children.(!pos) <- 0;
        pos := (!pos + 1);
      done;
      let item = ref (0) in
      let next_node = ref (1) in
      while (!item < 512) do
        let length = ref ((5 + (((!item * 17) + !depot) mod 8))) in
        pos := 0;
        while (!pos < !length) do
          let symbol = ref (((((((!item / 11) * (!pos + 7)) * 13) + (!item * (19 + !pos))) + (!depot * 5)) mod 16)) in
          if (!pos < 3) then begin
            symbol := ((((!item / 19) * (!pos + 7)) + (!depot * 3)) mod 16);
          end;
          letters.(!pos) <- !symbol;
          pos := (!pos + 1);
        done;
        let node_id = ref (0) in
        pos := 0;
        while (!pos < !length) do
          let edge = ref (((!node_id * 16) + letters.(!pos))) in
          let child = ref (children.(!edge)) in
          if (!child = 0) then begin
            child := !next_node;
            next_node := (!next_node + 1);
            children.(!edge) <- !child;
            counts.(!child) <- 0;
          end;
          counts.(!child) <- (counts.(!child) + 1);
          node_id := !child;
          pos := (!pos + 1);
        done;
        node_id := 0;
        pos := 0;
        while (!pos < (!length - 2)) do
          node_id := children.(((!node_id * 16) + letters.(!pos)));
          digest := (mix (!digest) (counts.(!node_id)));
          pos := (!pos + 1);
        done;
        item := (!item + 1);
      done;
      digest := (mix (!digest) (!next_node));
      depot := (!depot + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
