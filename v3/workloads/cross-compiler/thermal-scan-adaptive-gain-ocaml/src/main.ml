(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let band_exposure = Array.make 16 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let frame = ref (0) in
    while (!frame < 32) do
      let band = ref (0) in
      while (!band < 16) do
        band_exposure.(!band) <- 0;
        band := (!band + 1);
      done;
      let sample = ref (0) in
      while (!sample < 16384) do
        let x = ref ((!sample mod 128)) in
        let y = ref ((!sample / 128)) in
        let raw_peak = ref ((((((73 * !x) + (47 * !y)) + (17 * !frame)) + ((!x * !y) * 3)) mod 4096)) in
        let dark = ref ((80 + (((11 * !x) + (5 * !frame)) mod 240))) in
        let gain = ref ((4 + (((!x / 8) + !frame) mod 7))) in
        let corrected = ref ((!raw_peak - !dark)) in
        if (!corrected < 0) then begin
          corrected := 0;
        end;
        if (((((29 * !x) + (17 * !y)) + (7 * !frame)) mod 119) < 21) then begin
          corrected := ((!corrected / 4) + 704);
        end else begin
          corrected := ((!corrected * !gain) / 8);
        end;
        if (!corrected > 4095) then begin
          corrected := 4095;
        end;
        band := (!x / 8);
        band_exposure.(!band) <- (band_exposure.(!band) + !corrected);
        sample := (!sample + 1);
      done;
      band := 0;
      while (!band < 16) do
        digest := (mix (!digest) (band_exposure.(!band)));
        band := (!band + 1);
      done;
      frame := (!frame + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
