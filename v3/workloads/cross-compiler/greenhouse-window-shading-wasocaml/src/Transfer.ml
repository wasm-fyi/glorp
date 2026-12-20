exception StopLoop
exception NextIteration

let v_zone_light = Array.make 96 0
let v_lighting_minutes = Array.make 96 0
let v_curtain = Array.make 96 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_day = ref (0) in
  (begin
    while (!v_day < 30) do
      let v_room = ref (0) in
      (begin
        while (!v_room < 96) do
          v_lighting_minutes.(!v_room) <- 0;
          v_curtain.(!v_room) <- 0;
          v_room := (!v_room + 1);
          ();
          ()
        done
      end);
      let v_hour = ref (0) in
      (begin
        while (!v_hour < 112) do
          v_room := 0;
          (begin
            while (!v_room < 96) do
              let v_shade = ref (((((!v_room * 37) + (7 * (!v_hour / 5))) + (!v_day * 19)) mod 77)) in
              let v_solar = ref ((48 + (((!v_hour * 31) + (!v_day * 11)) mod 137))) in
              (if (!v_shade < 28) then begin
                v_solar := ((!v_solar * (23 + !v_shade)) / 63);
                ()
              end else begin
                ()
              end);
              let v_desired = ref ((((!v_room + (3 * !v_day)) mod 37) + 101)) in
              (if ((!v_solar > (!v_desired + 19)) && (v_curtain.(!v_room) < 4)) then begin
                v_curtain.(!v_room) <- (v_curtain.(!v_room) + 1);
                ()
              end else begin
                (if ((!v_solar < (!v_desired - 12)) && (v_curtain.(!v_room) > 0)) then begin
                  v_curtain.(!v_room) <- (v_curtain.(!v_room) - 1);
                  ()
                end else begin
                  ()
                end);
                ()
              end);
              v_zone_light.(!v_room) <- ((!v_solar * (8 - v_curtain.(!v_room))) / 8);
              v_room := (!v_room + 1);
              ();
              ()
            done
          end);
          v_room := 0;
          (begin
            while (!v_room < 96) do
              let v_diffuse = ref (((((v_zone_light.(!v_room) * 6) + v_zone_light.(((!v_room + 95) mod 96))) + v_zone_light.(((!v_room + 1) mod 96))) / 8)) in
              (if (!v_diffuse >= 96) then begin
                v_lighting_minutes.(!v_room) <- (v_lighting_minutes.(!v_room) + 5);
                ()
              end else begin
                ()
              end);
              v_room := (!v_room + 1);
              ();
              ()
            done
          end);
          v_hour := (!v_hour + 1);
          ();
          ()
        done
      end);
      v_room := 0;
      (begin
        while (!v_room < 96) do
          v_digest := (p_mix (!v_digest) (((v_lighting_minutes.(!v_room) * 3) + v_curtain.(!v_room))));
          v_room := (!v_room + 1);
          ();
          ()
        done
      end);
      v_day := (!v_day + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
