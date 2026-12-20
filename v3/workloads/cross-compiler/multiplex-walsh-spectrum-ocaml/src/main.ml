(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let sample_block = Array.make 256 0
let power = Array.make 256 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let instrument = ref (0) in
    while (!instrument < 32) do
      let bin = ref (0) in
      while (!bin < 256) do
        power.(!bin) <- 0;
        bin := (!bin + 1);
      done;
      let frame = ref (0) in
      while (!frame < 24) do
        let sample = ref (0) in
        while (!sample < 256) do
          let carriers = ref (0) in
          let lane = ref (1) in
          while (!lane <= 8) do
            let speaker = ref (((((!instrument * 37) + (!frame * 11)) + (!lane * 53)) mod 256)) in
            let code_sign = ref (1) in
            let address = ref (!sample) in
            while ((!address > 0) && (!speaker > 0)) do
              if (((!address mod 2) = 1) && ((!speaker mod 2) = 1)) then begin
                code_sign := (0 - !code_sign);
              end;
              address := (!address / 2);
              speaker := (!speaker / 2);
            done;
            carriers := (!carriers + (!code_sign * ((13 + (!lane * !lane)) + (!frame mod 7))));
            lane := (!lane + 1);
          done;
          sample_block.(!sample) <- ((!carriers + ((((!sample * 31) + (!instrument * 13)) + (!frame * 17)) mod 61)) - 30);
          sample := (!sample + 1);
        done;
        let stride = ref (1) in
        while (!stride < 256) do
          let group = ref (0) in
          while (!group < 256) do
            let item = ref (0) in
            while (!item < !stride) do
              let left = ref ((!group + !item)) in
              let right = ref ((!left + !stride)) in
              let a = ref (sample_block.(!left)) in
              let b = ref (sample_block.(!right)) in
              sample_block.(!left) <- (!a + !b);
              sample_block.(!right) <- (!a - !b);
              item := (!item + 1);
            done;
            group := (!group + (!stride * 2));
          done;
          stride := (!stride * 2);
        done;
        bin := 0;
        while (!bin < 256) do
          let coefficient = ref (sample_block.(!bin)) in
          if (!coefficient < 0) then begin
            coefficient := (0 - !coefficient);
          end;
          power.(!bin) <- (power.(!bin) + !coefficient);
          bin := (!bin + 1);
        done;
        frame := (!frame + 1);
      done;
      let place = ref (0) in
      while (!place < 12) do
        let best = ref (0) in
        bin := 1;
        while (!bin < 256) do
          if (power.(!bin) > power.(!best)) then begin
            best := !bin;
          end;
          bin := (!bin + 1);
        done;
        digest := (mix (!digest) (!best));
        digest := (mix (!digest) (power.(!best)));
        power.(!best) <- 0;
        place := (!place + 1);
      done;
      instrument := (!instrument + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
