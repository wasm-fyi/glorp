(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let previous_cost = Array.make 8 0
let step_cost = Array.make 8 0
let backtrace = Array.make 12288 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let session = ref (0) in
    while (!session < 16) do
      let state = ref (0) in
      while (!state < 8) do
        previous_cost.(!state) <- (((!state + !session) mod 8) * 17);
        state := (!state + 1);
      done;
      let tick = ref (0) in
      while (!tick < 1536) do
        let hidden = ref (((((!tick / 21) + !session) + ((!tick / 93) * 5)) mod 8)) in
        let observed = ref (((((!hidden * 13) + 5) + (((!tick * 19) + (!session * 7)) mod 11)) mod 37)) in
        if ((!tick mod 19) < 3) then begin
          observed := (((!tick * 31) + (!session * 13)) mod 37);
        end;
        state := 0;
        while (!state < 8) do
          let emission = ref ((!observed - (((!state * 13) + 10) mod 37))) in
          let choice = ref (0) in
          let best = ref (10000000) in
          let prior = ref (0) in
          while (!prior < 8) do
            let change = ref ((((8 + !state) - !prior) mod 8)) in
            let cost = ref (((previous_cost.(!prior) + (!change * !change)) + 3)) in
            if (!change = 7) then begin
              cost := (previous_cost.(!prior) + 6);
            end;
            if (!cost < !best) then begin
              best := !cost;
              choice := !prior;
            end;
            prior := (!prior + 1);
          done;
          step_cost.(!state) <- (!best + (!emission * !emission));
          backtrace.(((!tick * 8) + !state)) <- !choice;
          state := (!state + 1);
        done;
        state := 0;
        while (!state < 8) do
          previous_cost.(!state) <- step_cost.(!state);
          state := (!state + 1);
        done;
        tick := (!tick + 1);
      done;
      let best_state = ref (0) in
      state := 1;
      while (!state < 8) do
        if (previous_cost.(!state) < previous_cost.(!best_state)) then begin
          best_state := !state;
        end;
        state := (!state + 1);
      done;
      digest := (mix (!digest) (previous_cost.(!best_state)));
      while (!tick > 0) do
        tick := (!tick - 1);
        digest := (mix (!digest) (!best_state));
        best_state := backtrace.(((!tick * 8) + !best_state));
      done;
      session := (!session + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
