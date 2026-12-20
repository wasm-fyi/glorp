(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let extrema = Array.make 3072 0
let cycle_histogram = Array.make 144 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let sensor = ref (0) in
    while (!sensor < 32) do
      let bucket = ref (0) in
      while (!bucket < 144) do
        cycle_histogram.(!bucket) <- 0;
        bucket := (!bucket + 1);
      done;
      let count = ref (0) in
      let direction = ref (0) in
      let prev = ref (0) in
      let sample = ref (0) in
      while (!sample < 3072) do
        let phase = ref (((!sample * (3 + (!sensor mod 5))) mod 190)) in
        if (!phase > 95) then begin
          phase := (190 - !phase);
        end;
        let reading = ref (((768 + (!phase * (5 + ((!sample / 317) mod 5)))) + (((!sample * 19) + (!sensor * 71)) mod 143))) in
        let following = ref (0) in
        if (!reading > !prev) then begin
          following := 1;
        end else if (!reading < !prev) then begin
          following := 2;
        end;
        let reversal = ref (0) in
        if (!sample = 0) then begin
          reversal := 1;
          following := 0;
          prev := !reading;
        end else if ((!direction <> 0) && (!following <> 0) && (!direction <> !following)) then begin
          reversal := 1;
        end;
        if (!reversal > 0) then begin
          extrema.(!count) <- !prev;
          count := (!count + 1);
          let more = ref (1) in
          while ((!count >= 4) && (!more > 0)) do
            let left = ref ((extrema.((!count - 3)) - extrema.((!count - 4)))) in
            let middle = ref ((extrema.((!count - 2)) - extrema.((!count - 3)))) in
            let right = ref ((extrema.((!count - 1)) - extrema.((!count - 2)))) in
            if (!left < 0) then begin
              left := (0 - !left);
            end;
            if (!middle < 0) then begin
              middle := (0 - !middle);
            end;
            if (!right < 0) then begin
              right := (0 - !right);
            end;
            if ((!middle <= !left) && (!middle <= !right)) then begin
              bucket := (!middle / 8);
              cycle_histogram.(!bucket) <- (cycle_histogram.(!bucket) + 2);
              extrema.((!count - 3)) <- extrema.((!count - 1));
              count := (!count - 2);
            end else begin
              more := 0;
            end;
          done;
        end;
        if (!following > 0) then begin
          direction := !following;
        end;
        prev := !reading;
        sample := (!sample + 1);
      done;
      if (!prev <> extrema.((!count - 1))) then begin
        extrema.(!count) <- !prev;
        count := (!count + 1);
      end;
      let i = ref (1) in
      while (!i < !count) do
        let partial = ref ((extrema.(!i) - extrema.((!i - 1)))) in
        if (!partial < 0) then begin
          partial := (0 - !partial);
        end;
        bucket := (!partial / 8);
        cycle_histogram.(!bucket) <- (cycle_histogram.(!bucket) + 1);
        i := (!i + 1);
      done;
      bucket := 0;
      while (!bucket < 144) do
        digest := (mix (!digest) (cycle_histogram.(!bucket)));
        bucket := (!bucket + 1);
      done;
      sensor := (!sensor + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
