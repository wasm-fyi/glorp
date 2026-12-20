(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let run_key = Array.make 4096 0
let run_amount = Array.make 4096 0
let cursors = Array.make 16 0
let winners = Array.make 32 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let day = ref (0) in
    while (!day < 24) do
      let run_id = ref (0) in
      while (!run_id < 16) do
        let timestamp = ref ((((!run_id * 19) + (!day * 13)) mod 59)) in
        let index = ref (0) in
        while (!index < 256) do
          timestamp := (!timestamp + (((((!run_id * 37) + (!index * 97)) + (!day * 71)) + ((!index / 19) * 13)) mod 9));
          let offset = ref (((!run_id * 256) + !index)) in
          run_key.(!offset) <- !timestamp;
          run_amount.(!offset) <- (((((!run_id * 19) + (!index * 23)) + (!day * 17)) mod 101) + 1);
          index := (!index + 1);
        done;
        cursors.(!run_id) <- 0;
        winners.((16 + !run_id)) <- !run_id;
        run_id := (!run_id + 1);
      done;
      let node_id = ref (15) in
      while (!node_id > 0) do
        let left = ref (winners.((2 * !node_id))) in
        let right = ref (winners.(((2 * !node_id) + 1))) in
        let candidate = ref (!right) in
        if (run_key.((256 * !left)) <= run_key.((256 * !right))) then begin
          candidate := !left;
        end;
        winners.(!node_id) <- !candidate;
        node_id := (!node_id - 1);
      done;
      let last_key = ref (16384) in
      let quantity = ref (0) in
      let input_count = ref (0) in
      while (!input_count < 4096) do
        run_id := winners.(1);
        let cursor = ref (cursors.(!run_id)) in
        let offset = ref (((!run_id * 256) + !cursor)) in
        let key = ref (run_key.(!offset)) in
        if (!key <> !last_key) then begin
          if (!quantity > 0) then begin
            digest := (mix (!digest) (!last_key));
            digest := (mix (!digest) (!quantity));
          end;
          last_key := !key;
          quantity := 0;
        end;
        quantity := (!quantity + run_amount.(!offset));
        digest := (mix (!digest) (!run_id));
        cursors.(!run_id) <- (!cursor + 1);
        node_id := ((16 + !run_id) / 2);
        while (!node_id > 0) do
          let left = ref (winners.((2 * !node_id))) in
          let right = ref (winners.(((2 * !node_id) + 1))) in
          let left_key = ref (16384) in
          let right_key = ref (16384) in
          let front = ref (cursors.(!left)) in
          if (!front < 256) then begin
            left_key := run_key.(((256 * !left) + !front));
          end;
          front := cursors.(!right);
          if (!front < 256) then begin
            right_key := run_key.(((256 * !right) + !front));
          end;
          let candidate = ref (!right) in
          if (!left_key <= !right_key) then begin
            candidate := !left;
          end;
          winners.(!node_id) <- !candidate;
          node_id := (!node_id / 2);
        done;
        input_count := (!input_count + 1);
      done;
      digest := (mix (!digest) (!last_key));
      digest := (mix (!digest) (!quantity));
      day := (!day + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
