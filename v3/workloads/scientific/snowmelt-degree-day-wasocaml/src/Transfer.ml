exception StopLoop
exception NextIteration

let v_snow = Array.make 48 0
let v_frozen = Array.make 48 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_year = ref (0) in
    while (!v_year < 33) do
      (begin
        let v_basin = ref (0) in
        while (!v_basin < 48) do
          v_snow.(!v_basin) <- (410 + (!v_basin * 13));
          v_frozen.(!v_basin) <- 39;
          ();
          v_basin := (!v_basin + 1);
          ();
          ()
        done
      end);
      (begin
        let v_day = ref (0) in
        while (!v_day < 180) do
          let v_loose_season = ref (((!v_day / 6) - 15)) in
          (begin
            let v_basin = ref (0) in
            while (!v_basin < 48) do
              let v_temp = ref ((((!v_loose_season + ((((!v_day * 19) + (!v_basin * 13)) + (!v_year * 17)) mod 17)) - 8) - (!v_basin / 11))) in
              let v_rain = ref ((((((!v_day * 13) + (!v_basin * 31)) + (!v_year * 7)) + ((!v_day / 19) * 11)) mod 38)) in
              let v_surface = ref (0) in
              (if (!v_temp <= 0) then begin
                v_snow.(!v_basin) <- (v_snow.(!v_basin) + !v_rain);
                let v_freeze = ref ((v_frozen.(!v_basin) - !v_temp)) in
                v_frozen.(!v_basin) <- (if (!v_freeze > 90) then 90 else !v_freeze);
                ()
              end else begin
                let v_potential = ref (((!v_temp * (3 + (!v_basin mod 4))) + (!v_rain / 3))) in
                let v_thaw = ref ((if (!v_potential > v_frozen.(!v_basin)) then v_frozen.(!v_basin) else !v_potential)) in
                v_frozen.(!v_basin) <- (v_frozen.(!v_basin) - !v_thaw);
                v_potential := (!v_potential - !v_thaw);
                let v_water = ref ((if (!v_potential > v_snow.(!v_basin)) then v_snow.(!v_basin) else !v_potential)) in
                v_snow.(!v_basin) <- (v_snow.(!v_basin) - !v_water);
                v_surface := (!v_water + !v_rain);
                ()
              end);
              (if ((!v_day mod 3) = 0) then begin
                v_digest := (((((!v_digest * 31) + (!v_surface * 17)) + v_snow.(!v_basin)) + (v_frozen.(!v_basin) * 3)) mod 16777213);
                ()
              end else begin
                ()
              end);
              ();
              v_basin := (!v_basin + 1);
              ();
              ()
            done
          end);
          ();
          v_day := (!v_day + 1);
          ();
          ()
        done
      end);
      ();
      v_year := (!v_year + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
