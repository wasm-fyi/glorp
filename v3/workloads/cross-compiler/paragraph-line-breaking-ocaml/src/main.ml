(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let word_width = Array.make 384 0
let break_fee = Array.make 384 0
let plan_cost = Array.make 385 0
let line_stop = Array.make 384 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let document = ref (0) in
    while (!document < 40) do
      let words = ref ((300 + ((!document * 47) mod 85))) in
      let margin = ref ((92 + (!document mod 41))) in
      let pos = ref (0) in
      while (!pos < !words) do
        word_width.(!pos) <- (2 + ((((!pos * 13) + (!document * 7)) + ((!pos / 11) * 19)) mod 19));
        break_fee.(!pos) <- (((!pos * 19) + (!document * 17)) mod 79);
        pos := (!pos + 1);
      done;
      plan_cost.(!words) <- 0;
      pos := !words;
      while (!pos > 0) do
        pos := (!pos - 1);
        let width = ref (0) in
        let best = ref (100000000) in
        let best_end = ref ((!pos + 1)) in
        let next_pos = ref (!pos) in
        while ((!next_pos < !words) && (!width <= !margin)) do
          width := (!width + word_width.(!next_pos));
          if (!width <= !margin) then begin
            let remaining = ref ((!margin - !width)) in
            let fee = ref (plan_cost.((!next_pos + 1))) in
            if ((!next_pos + 1) < !words) then begin
              fee := ((!fee + ((!remaining * !remaining) * !remaining)) + break_fee.(!next_pos));
            end;
            if (!fee < !best) then begin
              best := !fee;
              best_end := (!next_pos + 1);
            end;
          end;
          width := (!width + 2);
          next_pos := (!next_pos + 1);
        done;
        plan_cost.(!pos) <- !best;
        line_stop.(!pos) <- !best_end;
      done;
      digest := (mix (!digest) (plan_cost.(0)));
      pos := 0;
      while (!pos < !words) do
        let next_pos = ref (line_stop.(!pos)) in
        digest := (mix (!digest) ((!next_pos - !pos)));
        pos := !next_pos;
      done;
      document := (!document + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
