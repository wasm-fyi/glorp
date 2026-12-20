(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let incident = Array.make 1536 0
let incidence_next = Array.make 3072 0
let incidence_item = Array.make 3072 0
let forbidden = Array.make 128 0
let batch_color = Array.make 1536 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let scene = ref (0) in
    while (!scene < 32) do
      let node_id = ref (0) in
      while (!node_id < 1536) do
        incident.(!node_id) <- 0;
        node_id := (!node_id + 1);
      done;
      let color = ref (0) in
      while (!color < 128) do
        forbidden.(!color) <- 0;
        color := (!color + 1);
      done;
      let edge = ref (0) in
      while (!edge < 1536) do
        let first = ref (((((!edge * 71) + ((!edge / 11) * 47)) + (!scene * 29)) mod 1536)) in
        let second = ref ((((!first + 1) + (((!edge * 31) + (!scene * 17)) mod 53)) mod 1536)) in
        let side_id = ref (0) in
        while (!side_id < 2) do
          node_id := !first;
          if (!side_id = 1) then begin
            node_id := !second;
          end;
          let item = ref (incident.(!node_id)) in
          while (!item > 0) do
            let prev = ref (incidence_item.((!item - 1))) in
            color := batch_color.(!prev);
            forbidden.(!color) <- (!edge + 1);
            item := incidence_next.((!item - 1));
          done;
          side_id := (!side_id + 1);
        done;
        color := 0;
        while (forbidden.(!color) = (!edge + 1)) do
          color := (!color + 1);
        done;
        batch_color.(!edge) <- !color;
        let base = ref ((2 * !edge)) in
        incidence_item.(!base) <- !edge;
        incidence_item.((!base + 1)) <- !edge;
        incidence_next.(!base) <- incident.(!first);
        incidence_next.((!base + 1)) <- incident.(!second);
        incident.(!first) <- (!base + 1);
        incident.(!second) <- (!base + 2);
        digest := (mix (!digest) (!color));
        edge := (!edge + 1);
      done;
      scene := (!scene + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
