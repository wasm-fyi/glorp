(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let readings = Array.make 1536 0
let residuals = Array.make 1536 0
let packet = Array.make 32768 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let record_id = ref (0) in
    while (!record_id < 24) do
      let offset = ref (0) in
      let previous = ref (1024) in
      let i = ref (0) in
      while (!i < 1536) do
        let sample = ref (((960 + ((!i / 48) * 7)) + ((!i mod 48) * (1 + ((!record_id + (!i / 193)) mod 5))))) in
        sample := (!sample + (((!i * 11) + (!record_id * 31)) mod (3 + ((!i / 128) mod 17))));
        let delta = ref ((!sample - !previous)) in
        let code = ref ((2 * !delta)) in
        if (!delta < 0) then begin
          code := ((0 - (2 * !delta)) - 1);
        end;
        readings.(!i) <- !sample;
        residuals.(!i) <- !code;
        previous := !sample;
        i := (!i + 1);
      done;
      let base = ref (0) in
      while (!base < 1536) do
        let sum = ref (0) in
        i := !base;
        while (!i < (!base + 48)) do
          sum := (!sum + residuals.(!i));
          i := (!i + 1);
        done;
        let divisor = ref (1) in
        while ((!divisor * 96) < !sum) do
          divisor := (!divisor * 2);
        done;
        packet.(!offset) <- !divisor;
        offset := (!offset + 1);
        i := !base;
        while (!i < (!base + 48)) do
          let code = ref (residuals.(!i)) in
          let prefix = ref ((!code / !divisor)) in
          while (!prefix > 0) do
            packet.(!offset) <- 0;
            offset := (!offset + 1);
            prefix := (!prefix - 1);
          done;
          packet.(!offset) <- 1;
          offset := (!offset + 1);
          let remain = ref ((!code mod !divisor)) in
          let weight = ref (1) in
          while (!weight < !divisor) do
            packet.(!offset) <- ((!remain / !weight) mod 2);
            offset := (!offset + 1);
            weight := (!weight * 2);
          done;
          i := (!i + 1);
        done;
        base := (!base + 48);
      done;
      digest := (mix (!digest) (!offset));
      previous := 1024;
      offset := 0;
      base := 0;
      while (!base < 1536) do
        let divisor = ref (packet.(!offset)) in
        offset := (!offset + 1);
        i := !base;
        while (!i < (!base + 48)) do
          let code = ref (0) in
          while (packet.(!offset) = 0) do
            code := (!code + !divisor);
            offset := (!offset + 1);
          done;
          offset := (!offset + 1);
          let weight = ref (1) in
          while (!weight < !divisor) do
            code := (!code + (!weight * packet.(!offset)));
            offset := (!offset + 1);
            weight := (!weight * 2);
          done;
          let delta = ref ((!code / 2)) in
          if ((!code mod 2) > 0) then begin
            delta := ((0 - !delta) - 1);
          end;
          previous := (!previous + !delta);
          digest := (mix (!digest) ((!previous + readings.(!i))));
          i := (!i + 1);
        done;
        base := (!base + 48);
      done;
      record_id := (!record_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
