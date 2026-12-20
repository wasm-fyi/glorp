(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let coverage_mask = Array.make 4096 0
let pending_mask = Array.make 4096 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let frame = ref (0) in
    while (!frame < 25) do
      let pixel = ref (0) in
      while (!pixel < 4096) do
        let x = ref ((!pixel mod 64)) in
        let y = ref ((!pixel / 64)) in
        let footprint = ref (((((((!x / 9) * (!y / 7)) + (!frame * (!y / 11))) + (!x * 3)) + (!y * 5)) mod 47)) in
        let assigned = ref (0) in
        if ((!footprint < 18) || (((((!x + !y) + !frame) mod 16) < 10) && ((((!x + (3 * !y)) + !frame) mod 37) < 25))) then begin
          assigned := 1;
        end;
        if (((((!x * 13) + (!y * 19)) + (!frame * 17)) mod 61) < 4) then begin
          assigned := (1 - !assigned);
        end;
        coverage_mask.(!pixel) <- !assigned;
        pixel := (!pixel + 1);
      done;
      let phase = ref (0) in
      while (!phase < 4) do
        pixel := 0;
        while (!pixel < 4096) do
          let count = ref (coverage_mask.(!pixel)) in
          if ((!pixel mod 64) > 0) then begin
            count := (!count + coverage_mask.((!pixel - 1)));
          end;
          if ((!pixel mod 64) < 63) then begin
            count := (!count + coverage_mask.((!pixel + 1)));
          end;
          if (!pixel >= 64) then begin
            count := (!count + coverage_mask.((!pixel - 64)));
          end;
          if (!pixel < 4032) then begin
            count := (!count + coverage_mask.((!pixel + 64)));
          end;
          let assigned = ref (0) in
          if ((!phase = 0) || (!phase = 3)) then begin
            if (!count = 5) then begin
              assigned := 1;
            end;
          end else begin
            if (!count > 0) then begin
              assigned := 1;
            end;
          end;
          pending_mask.(!pixel) <- !assigned;
          pixel := (!pixel + 1);
        done;
        pixel := 0;
        while (!pixel < 4096) do
          coverage_mask.(!pixel) <- pending_mask.(!pixel);
          pixel := (!pixel + 1);
        done;
        phase := (!phase + 1);
      done;
      let y = ref (0) in
      while (!y < 64) do
        let x = ref (0) in
        let runs = ref (0) in
        let prev = ref (0) in
        let pixels = ref (0) in
        while (!x < 64) do
          let value = ref (coverage_mask.(((!y * 64) + !x))) in
          if (!value > !prev) then begin
            runs := (!runs + 1);
          end;
          pixels := (!pixels + !value);
          prev := !value;
          x := (!x + 1);
        done;
        digest := (mix (!digest) (((65 * !runs) + !pixels)));
        y := (!y + 1);
      done;
      frame := (!frame + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
