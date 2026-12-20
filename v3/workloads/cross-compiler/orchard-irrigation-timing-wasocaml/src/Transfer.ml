exception StopLoop
exception NextIteration

let v_moisture = Array.make 128 0
let v_duty = Array.make 128 0
let v_flow = Array.make 128 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_weather = ref (0) in
  (begin
    while (!v_weather < 36) do
      let v_sector = ref (0) in
      (begin
        while (!v_sector < 128) do
          v_duty.(!v_sector) <- 0;
          v_flow.(!v_sector) <- 0;
          v_sector := (!v_sector + 1);
          ();
          ()
        done
      end);
      v_sector := 0;
      (begin
        while (!v_sector < 128) do
          v_moisture.(!v_sector) <- ((((19 * !v_sector) + (23 * !v_weather)) mod 213) + 310);
          v_sector := (!v_sector + 1);
          ();
          ()
        done
      end);
      let v_tick = ref (0) in
      (begin
        while (!v_tick < 218) do
          v_sector := 0;
          (begin
            while (!v_sector < 128) do
              let v_dry = ref ((((((17 * !v_sector) + (11 * !v_tick)) + (!v_weather * 5)) mod 14) + 2)) in
              let v_rain_amount = ref ((((7 * !v_tick) + (!v_weather * 19)) mod 89)) in
              (if (!v_rain_amount < 9) then begin
                v_dry := (!v_dry - 17);
                ()
              end else begin
                ()
              end);
              (if ((v_moisture.(!v_sector) < 290) && (v_duty.(!v_sector) < 5)) then begin
                v_duty.(!v_sector) <- (v_duty.(!v_sector) + 1);
                ()
              end else begin
                (if ((v_moisture.(!v_sector) > 431) && (v_duty.(!v_sector) > 0)) then begin
                  v_duty.(!v_sector) <- (v_duty.(!v_sector) - 1);
                  ()
                end else begin
                  ()
                end);
                ()
              end);
              let v_delivered = ref ((v_duty.(!v_sector) * (3 + (!v_sector mod 4)))) in
              v_flow.(!v_sector) <- (v_flow.(!v_sector) + !v_delivered);
              v_moisture.(!v_sector) <- ((v_moisture.(!v_sector) - !v_dry) + !v_delivered);
              v_sector := (!v_sector + 1);
              ();
              ()
            done
          end);
          v_tick := (!v_tick + 1);
          ();
          ()
        done
      end);
      v_sector := 0;
      (begin
        while (!v_sector < 128) do
          v_digest := (p_mix (!v_digest) (((v_moisture.(!v_sector) + (v_flow.(!v_sector) * 3)) + v_duty.(!v_sector))));
          v_sector := (!v_sector + 1);
          ();
          ()
        done
      end);
      v_weather := (!v_weather + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
