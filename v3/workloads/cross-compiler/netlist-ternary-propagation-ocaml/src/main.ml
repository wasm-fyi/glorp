(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let node_a = Array.make 768 0
let node_b = Array.make 768 0
let gate_kind = Array.make 768 0
let levels = Array.make 768 0
let previous = Array.make 768 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let board = ref (0) in
    while (!board < 24) do
      let node_id = ref (0) in
      while (!node_id < 768) do
        previous.(!node_id) <- 2;
        if (!node_id >= 32) then begin
          node_a.(!node_id) <- ((((!node_id * 17) + ((!node_id / 31) * 73)) + (!board * 19)) mod !node_id);
          node_b.(!node_id) <- ((((!node_id * 71) + ((!node_id / 17) * 31)) + (!board * 43)) mod !node_id);
          gate_kind.(!node_id) <- (((!node_id * 17) + (!board * 13)) mod 5);
        end;
        node_id := (!node_id + 1);
      done;
      let pattern = ref (0) in
      while (!pattern < 96) do
        node_id := 0;
        while (!node_id < 32) do
          let seed = ref (((((!node_id * 13) + (!pattern * (31 + (!node_id mod 7)))) + (!board * 19)) mod 43)) in
          levels.(!node_id) <- (!seed mod 2);
          if (!seed < 7) then begin
            levels.(!node_id) <- 2;
          end;
          node_id := (!node_id + 1);
        done;
        while (!node_id < 768) do
          let i = ref (node_a.(!node_id)) in
          let j = ref (node_b.(!node_id)) in
          let a = ref (levels.(!i)) in
          let b = ref (levels.(!j)) in
          let op = ref (gate_kind.(!node_id)) in
          let value = ref (2) in
          if (!op = 0) then begin
            if ((!a = 0) || (!b = 0)) then begin
              value := 0;
            end else if ((!a = 1) && (!b = 1)) then begin
              value := 1;
            end;
          end else if (!op = 1) then begin
            if ((!a = 1) || (!b = 1)) then begin
              value := 1;
            end else if ((!a = 0) && (!b = 0)) then begin
              value := 0;
            end;
          end else if (!op = 2) then begin
            if ((!a < 2) && (!b < 2)) then begin
              value := ((!a + !b) mod 2);
            end;
          end else if (!op = 3) then begin
            if (!a < 2) then begin
              value := (1 - !a);
            end;
          end else begin
            if (!a = !b) then begin
              value := !a;
            end;
          end;
          levels.(!node_id) <- !value;
          if ((!node_id >= 704) && (!value <> previous.(!node_id))) then begin
            digest := (mix (!digest) (((!node_id * 3) + !value)));
          end;
          previous.(!node_id) <- !value;
          node_id := (!node_id + 1);
        done;
        digest := (mix (!digest) (!pattern));
        pattern := (!pattern + 1);
      done;
      board := (!board + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
