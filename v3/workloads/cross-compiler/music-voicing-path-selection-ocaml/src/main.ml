(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let candidate_low = Array.make 96 0
let candidate_high = Array.make 96 0
let previous_score = Array.make 96 0
let next_score = Array.make 96 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let piece = ref (0) in
    while (!piece < 28) do
      let item = ref (0) in
      while (!item < 96) do
        candidate_low.(!item) <- 0;
        candidate_high.(!item) <- 0;
        previous_score.(!item) <- 0;
        item := (!item + 1);
      done;
      let beat = ref (0) in
      while (!beat < 384) do
        let root = ref (((((!beat * 17) + ((!beat / 5) * 3)) + (!piece * 11)) mod 12)) in
        let quality = ref ((((!beat / 7) + (!piece * 11)) mod 4)) in
        let phrase = ref ((!beat mod 16)) in
        item := 0;
        while (!item < 96) do
          let low = ref (((39 + !root) + (((!item * 7) + (!piece * 11)) mod 25))) in
          let high = ref (((!low + 7) + (((!quality * 71) + (!item * 17)) mod 22))) in
          let score = ref (1000000) in
          if (((!high - !low) <= 22) && (!high < 92)) then begin
            let local_cost = ref (((((!high / 3) + (!low / 5)) + (!quality * 17)) mod 23)) in
            if ((!phrase = 15) && ((!item mod 4) <> 0)) then begin
              local_cost := (!local_cost + 47);
            end;
            if (!beat = 0) then begin
              score := !local_cost;
            end else begin
              let previous = ref (0) in
              while (!previous < 96) do
                let lower_jump = ref ((!low - candidate_low.(!previous))) in
                let upper_jump = ref ((!high - candidate_high.(!previous))) in
                if (!lower_jump < 0) then begin
                  lower_jump := (0 - !lower_jump);
                end;
                if (!upper_jump < 0) then begin
                  upper_jump := (0 - !upper_jump);
                end;
                let step = ref ((((previous_score.(!previous) + (3 * !lower_jump)) + (5 * !upper_jump)) + !local_cost)) in
                if (((!lower_jump + !upper_jump) < 21) && (!step < !score)) then begin
                  score := !step;
                end;
                previous := (!previous + 1);
              done;
            end;
          end;
          next_score.(!item) <- !score;
          item := (!item + 1);
        done;
        let best = ref (1000000) in
        item := 0;
        while (!item < 96) do
          candidate_low.(!item) <- ((39 + !root) + (((!item * 7) + (!piece * 11)) mod 25));
          candidate_high.(!item) <- ((candidate_low.(!item) + 7) + (((!quality * 71) + (!item * 17)) mod 22));
          previous_score.(!item) <- next_score.(!item);
          if (next_score.(!item) < !best) then begin
            best := next_score.(!item);
          end;
          item := (!item + 1);
        done;
        digest := (mix (!digest) (!best));
        beat := (!beat + 1);
      done;
      piece := (!piece + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
