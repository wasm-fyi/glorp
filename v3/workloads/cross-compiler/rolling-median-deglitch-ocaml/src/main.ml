(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let window = Array.make 128 0
let histogram = Array.make 256 0
let buckets = Array.make 16 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let channel = ref (0) in
    while (!channel < 28) do
      let value = ref (0) in
      while (!value < 256) do
        histogram.(!value) <- 0;
        value := (!value + 1);
      done;
      let group = ref (0) in
      while (!group < 16) do
        buckets.(!group) <- 0;
        group := (!group + 1);
      done;
      let sample = ref (0) in
      let corrected = ref (0) in
      while (!sample < 4096) do
        let center = ref ((80 + ((((!sample / 17) * 19) + (!channel * 17)) mod 95))) in
        let reading = ref (((!center + (((!sample * 97) + (!channel * 73)) mod 37)) - 18)) in
        if (((((!sample * 53) + (!channel * 47)) + ((!sample / 13) * 19)) mod 83) < 6) then begin
          reading := (((!sample * 97) + (!channel * 19)) mod 256);
        end;
        let cursor = ref ((!sample mod 128)) in
        let count = ref ((!sample + 1)) in
        if (!sample >= 128) then begin
          let dropped = ref (window.(!cursor)) in
          histogram.(!dropped) <- (histogram.(!dropped) - 1);
          group := (!dropped / 16);
          buckets.(!group) <- (buckets.(!group) - 1);
          count := 128;
        end;
        window.(!cursor) <- !reading;
        histogram.(!reading) <- (histogram.(!reading) + 1);
        group := (!reading / 16);
        buckets.(!group) <- (buckets.(!group) + 1);
        let rank = ref (((!count + 1) / 2)) in
        group := 0;
        while (!rank > buckets.(!group)) do
          rank := (!rank - buckets.(!group));
          group := (!group + 1);
        done;
        let median = ref ((16 * !group)) in
        while (!rank > histogram.(!median)) do
          rank := (!rank - histogram.(!median));
          median := (!median + 1);
        done;
        let diff = ref ((!reading - !median)) in
        if (!diff < 0) then begin
          diff := (0 - !diff);
        end;
        if (!diff > (43 + (!channel mod 11))) then begin
          corrected := (!corrected + 1);
          reading := !median;
        end;
        digest := (mix (!digest) (!reading));
        sample := (!sample + 1);
      done;
      digest := (mix (!digest) (!corrected));
      channel := (!channel + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
