exception StopLoop
exception NextIteration

let v_stored = Array.make 1536 0
let v_capacity = Array.make 1536 0
let v_overflow = Array.make 1536 0
let v_exported = Array.make 1536 0
let v_receipts = Array.make 1536 0

let rec benchmark () =
  (begin
    let v_basin = ref (0) in
    while (!v_basin < 1536) do
      v_stored.(!v_basin) <- (14 + ((!v_basin * 11) mod 95));
      v_capacity.(!v_basin) <- (130 + ((!v_basin * 17) mod 113));
      v_overflow.(!v_basin) <- 0;
      v_exported.(!v_basin) <- 0;
      ();
      v_basin := (!v_basin + 1);
      ();
      ()
    done
  end);
  let v_checksum = ref (17) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 72) do
      (begin
        let v_basin = ref (0) in
        while (!v_basin < 1536) do
          v_receipts.(!v_basin) <- 0;
          ();
          v_basin := (!v_basin + 1);
          ();
          ()
        done
      end);
      (begin
        let v_basin = ref (0) in
        while (!v_basin < 1536) do
          let v_rain = ref (((((13 * !v_tick) + (19 * !v_basin)) + (7 * (!v_basin / 17))) mod 41)) in
          let v_water = ref (((v_stored.(!v_basin) + !v_rain) - ((!v_basin + !v_tick) mod 5))) in
          (if (!v_water < 0) then begin
            v_water := 0;
            ()
          end else begin
            ()
          end);
          let v_spill = ref ((!v_water - v_capacity.(!v_basin))) in
          (if (!v_spill < 0) then begin
            v_spill := 0;
            ()
          end else begin
            ()
          end);
          v_overflow.(!v_basin) <- (v_overflow.(!v_basin) + !v_spill);
          let v_release = ref (!v_spill) in
          (if (!v_water > (v_capacity.(!v_basin) / 2)) then begin
            v_release := (!v_release + ((8 + (!v_basin mod 19)) + (!v_basin mod 9)));
            ()
          end else begin
            ()
          end);
          v_stored.(!v_basin) <- (!v_water - !v_release);
          (if ((!v_basin mod 23) = 0) then begin
            v_exported.(!v_basin) <- (v_exported.(!v_basin) + !v_release);
            ()
          end else begin
            v_receipts.((((29 * !v_basin) + 17) mod 1536)) <- (v_receipts.((((29 * !v_basin) + 17) mod 1536)) + !v_release);
            ()
          end);
          ();
          v_basin := (!v_basin + 1);
          ();
          ()
        done
      end);
      let v_digest = ref ((17 + !v_tick)) in
      (begin
        let v_basin = ref (0) in
        while (!v_basin < 1536) do
          v_stored.(!v_basin) <- (v_stored.(!v_basin) + v_receipts.(!v_basin));
          v_digest := (((((31 * !v_digest) + (5 * v_stored.(!v_basin))) + (7 * v_exported.(!v_basin))) + (3 * v_overflow.(!v_basin))) mod 16777213);
          ();
          v_basin := (!v_basin + 1);
          ();
          ()
        done
      end);
      v_checksum := (((31 * !v_checksum) + !v_digest) mod 16777213);
      ();
      v_tick := (!v_tick + 1);
      ();
      ()
    done
  end);
  !v_checksum

let () = Callback.register "benchmark" benchmark
