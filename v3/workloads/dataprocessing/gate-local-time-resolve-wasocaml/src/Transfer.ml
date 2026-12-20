exception StopLoop
exception NextIteration

let v_local_minute = Array.make 419 0

let rec p_utc_offset argument_utc argument_spring argument_autumn =
  let v_utc = ref argument_utc in
  let v_spring = ref argument_spring in
  let v_autumn = ref argument_autumn in
  (if ((!v_utc >= !v_spring) && (!v_utc < !v_autumn)) then (~-(240)) else (~-(300)))

and p_resolve argument_wall argument_spring argument_autumn argument_take_later =
  let v_wall = ref argument_wall in
  let v_spring = ref argument_spring in
  let v_autumn = ref argument_autumn in
  let v_take_later = ref argument_take_later in
  let exception AppReturn of int in
  try
    let v_standard = ref ((!v_wall + 300)) in
    let v_daylight = ref ((!v_wall + 240)) in
    let v_standard_ok = ref (((!v_standard + (p_utc_offset (!v_standard) (!v_spring) (!v_autumn))) = !v_wall)) in
    let v_daylight_ok = ref (((!v_daylight + (p_utc_offset (!v_daylight) (!v_spring) (!v_autumn))) = !v_wall)) in
    (if (!v_standard_ok && ((not (!v_daylight_ok)) || !v_take_later)) then begin
      raise (AppReturn (!v_standard));
      ()
    end else begin
      ()
    end);
    (if !v_daylight_ok then begin
      raise (AppReturn (!v_daylight));
      ()
    end else begin
      ()
    end);
    raise (AppReturn ((~-(1))));
    ();
    0
  with AppReturn result -> result

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_airport = ref (0) in
    while (!v_airport < 31) do
      let v_spring = ref ((((65 + (!v_airport mod 8)) * 1440) + 420)) in
      let v_autumn = ref ((((302 + (!v_airport mod 6)) * 1440) + 360)) in
      (begin
        let v_season = ref (0) in
        while (!v_season < 2) do
          let v_transition = ref ((if (!v_season = 0) then (!v_spring - 300) else (!v_autumn - 300))) in
          (begin
            let v_slot = ref (0) in
            while (!v_slot < 419) do
              let v_delta = ref ((((((!v_slot * 119) + ((!v_slot / 37) * 31)) + (!v_airport * 9)) mod 3201) - 1600)) in
              v_local_minute.(!v_slot) <- (!v_transition + !v_delta);
              ();
              v_slot := (!v_slot + 1);
              ();
              ()
            done
          end);
          (begin
            let v_row = ref (0) in
            while (!v_row < 419) do
              let v_time = ref ((p_resolve (v_local_minute.(!v_row)) (!v_spring) (!v_autumn) (((!v_row mod 3) = 0)))) in
              let v_contribution = ref ((if (!v_time < 0) then 19 else ((!v_time mod 1440) + 73))) in
              v_digest := ((((!v_digest * 31) + (!v_contribution * 3)) + (!v_row mod 17)) mod 16777213);
              ();
              v_row := (!v_row + 1);
              ();
              ()
            done
          end);
          ();
          v_season := (!v_season + 1);
          ();
          ()
        done
      end);
      ();
      v_airport := (!v_airport + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
