(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let optimal = Array.make 769 0
let pending_cost = Array.make 769 0
let picks = Array.make 3845 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let center = ref (0) in
    while (!center < 28) do
      let demand = ref (0) in
      while (!demand <= 768) do
        optimal.(!demand) <- 999999;
        demand := (!demand + 1);
      done;
      optimal.(0) <- 0;
      let pack_kind = ref (0) in
      while (!pack_kind < 5) do
        let units = ref ((11 + (((!pack_kind * 23) + (!center * 7)) mod 43))) in
        let postage = ref (((!units * (4 + !pack_kind)) + (((!center * 31) + (!pack_kind * 19)) mod 53))) in
        let stock = ref ((6 + (((!center * 17) + (!pack_kind * 23)) mod 12))) in
        demand := 0;
        while (!demand <= 768) do
          let count = ref (0) in
          let balance = ref (!demand) in
          let best = ref (999999) in
          let best_count = ref (0) in
          while ((!balance >= 0) && (!count <= !stock)) do
            let proposed = ref ((optimal.(!balance) + (!count * !postage))) in
            if (!proposed < !best) then begin
              best := !proposed;
              best_count := !count;
            end;
            balance := (!balance - !units);
            count := (!count + 1);
          done;
          pending_cost.(!demand) <- !best;
          picks.(((!pack_kind * 769) + !demand)) <- !best_count;
          demand := (!demand + 1);
        done;
        demand := 0;
        while (!demand <= 768) do
          optimal.(!demand) <- pending_cost.(!demand);
          demand := (!demand + 1);
        done;
        pack_kind := (!pack_kind + 1);
      done;
      let index = ref (0) in
      while (!index < 80) do
        demand := (60 + (((!index * 17) + (!center * 13)) mod 654));
        let candidate = ref (!demand) in
        let chosen = ref (!demand) in
        let min_cost = ref (999999) in
        while (!candidate <= (!demand + 24)) do
          let fee = ref ((optimal.(!candidate) + (13 * (!candidate - !demand)))) in
          if (!fee < !min_cost) then begin
            min_cost := !fee;
            chosen := !candidate;
          end;
          candidate := (!candidate + 1);
        done;
        digest := (mix (!digest) (!min_cost));
        digest := (mix (!digest) (!chosen));
        if (!min_cost < 999999) then begin
          pack_kind := 5;
          while (!pack_kind > 0) do
            pack_kind := (!pack_kind - 1);
            let count = ref (picks.(((!pack_kind * 769) + !chosen))) in
            digest := (mix (!digest) (!count));
            let units = ref ((11 + (((!pack_kind * 23) + (!center * 7)) mod 43))) in
            chosen := (!chosen - (!count * !units));
          done;
        end;
        index := (!index + 1);
      done;
      center := (!center + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
