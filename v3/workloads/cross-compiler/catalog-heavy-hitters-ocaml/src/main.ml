(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let keys = Array.make 15 0
let scores = Array.make 15 0
let exact = Array.make 15 0
let orders = Array.make 19200 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let market = ref (0) in
    while (!market < 24) do
      let slot = ref (0) in
      while (!slot < 15) do
        keys.(!slot) <- 0;
        scores.(!slot) <- 0;
        exact.(!slot) <- 0;
        slot := (!slot + 1);
      done;
      let order = ref (0) in
      while (!order < 19200) do
        let sku = ref (((((!order * 83) + ((!order / 91) * 31)) + (!market * 37)) mod 8192)) in
        let channel = ref (((((!order * 31) + ((!order / 41) * 9)) + (!market * 11)) mod 89)) in
        if (!channel < 35) then begin
          sku := (((!market * 11) + ((!channel mod 3) * 79)) mod 8192);
        end else if (!channel < 51) then begin
          sku := (((!market * 13) + ((!channel mod 5) * 7)) mod 8192);
        end;
        orders.(!order) <- !sku;
        let vacancy = ref (15) in
        let match_slot = ref (15) in
        slot := 0;
        while (!slot < 15) do
          if ((scores.(!slot) = 0) && (!vacancy = 15)) then begin
            vacancy := !slot;
          end;
          if ((scores.(!slot) > 0) && (keys.(!slot) = !sku)) then begin
            match_slot := !slot;
          end;
          slot := (!slot + 1);
        done;
        if (!match_slot < 15) then begin
          scores.(!match_slot) <- (scores.(!match_slot) + 1);
        end else if (!vacancy < 15) then begin
          scores.(!vacancy) <- 1;
          keys.(!vacancy) <- !sku;
        end else begin
          slot := 0;
          while (!slot < 15) do
            scores.(!slot) <- (scores.(!slot) - 1);
            slot := (!slot + 1);
          done;
        end;
        order := (!order + 1);
      done;
      order := 0;
      while (!order < 19200) do
        slot := 0;
        while (!slot < 15) do
          if ((scores.(!slot) > 0) && (keys.(!slot) = orders.(!order))) then begin
            exact.(!slot) <- (exact.(!slot) + 1);
          end;
          slot := (!slot + 1);
        done;
        order := (!order + 1);
      done;
      let cutoff = ref (0) in
      let emitted = ref (1) in
      while (!emitted > 0) do
        let winner = ref (8192) in
        let count = ref (0) in
        slot := 0;
        while (!slot < 15) do
          if ((exact.(!slot) > 1200) && (keys.(!slot) >= !cutoff) && (keys.(!slot) < !winner)) then begin
            winner := keys.(!slot);
            count := exact.(!slot);
          end;
          slot := (!slot + 1);
        done;
        if (!winner < 8192) then begin
          digest := (mix (!digest) (!winner));
          digest := (mix (!digest) (!count));
          cutoff := (!winner + 1);
        end else begin
          emitted := 0;
        end;
      done;
      digest := (mix (!digest) (!market));
      market := (!market + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
