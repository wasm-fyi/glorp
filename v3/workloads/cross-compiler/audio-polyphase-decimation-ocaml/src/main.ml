(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let signal_block = Array.make 4128 0
let filter_tap = Array.make 32 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let track = ref (0) in
    while (!track < 30) do
      let slot = ref (0) in
      while (!slot < 32) do
        let distance = ref (!slot) in
        if (!slot >= 16) then begin
          distance := (31 - !slot);
        end;
        let coefficient = ref ((!distance * (!distance + 1))) in
        if (((!distance mod 6) < 3) && (!distance < 12)) then begin
          coefficient := (0 - !coefficient);
        end;
        filter_tap.(!slot) <- !coefficient;
        signal_block.(!slot) <- 0;
        slot := (!slot + 1);
      done;
      let i = ref (0) in
      while (!i < 4096) do
        let phase = ref (((!i * (31 + (!track mod 11))) mod 1024)) in
        if (!phase >= 512) then begin
          phase := (1023 - !phase);
        end;
        let overtone = ref ((((!i * (47 + (!track mod 13))) + ((!i / 79) * 17)) mod 576)) in
        if (!overtone >= 288) then begin
          overtone := (575 - !overtone);
        end;
        signal_block.((!i + 32)) <- ((((!phase - 256) * 31) + ((!overtone - 144) * 13)) + (((!i * 157) + (!track * 13)) mod 89));
        i := (!i + 1);
      done;
      let current = ref (0) in
      while (!current < 4096) do
        let phase = ref (0) in
        let filtered = ref (0) in
        while (!phase < 4) do
          slot := !phase;
          let partial = ref (0) in
          while (!slot < 32) do
            partial := (!partial + (filter_tap.(!slot) * signal_block.(((!current + 32) - !slot))));
            slot := (!slot + 4);
          done;
          filtered := (!filtered + !partial);
          phase := (!phase + 1);
        done;
        let sample = ref ((!filtered / 256)) in
        if (!sample > 16000) then begin
          let excess = ref ((!sample - 16000)) in
          sample := (16000 + (!excess / 4));
        end else if (!sample < (-(16000))) then begin
          let excess = ref ((!sample + 16000)) in
          sample := ((-(16000)) + (!excess / 4));
        end;
        digest := (mix (!digest) ((!sample + 65536)));
        current := (!current + 4);
      done;
      track := (!track + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
