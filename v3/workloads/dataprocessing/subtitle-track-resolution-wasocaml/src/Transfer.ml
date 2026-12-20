exception StopLoop
exception NextIteration

let v_start = Array.make 385 0
let v_finish = Array.make 385 0
let v_rank = Array.make 385 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_programme = ref (0) in
    while (!v_programme < 31) do
      (begin
        let v_cue = ref (0) in
        while (!v_cue < 385) do
          v_start.(!v_cue) <- (((!v_cue * 23) + ((!v_cue / 13) * (19 + !v_programme))) mod 2951);
          v_finish.(!v_cue) <- ((v_start.(!v_cue) + 12) + (((!v_cue * 7) + (!v_programme * 17)) mod 111));
          let v_style = ref (((!v_cue + !v_programme) mod 4)) in
          v_rank.(!v_cue) <- ((!v_style * 3) + (((!v_cue / 7) + !v_programme) mod 3));
          ();
          v_cue := (!v_cue + 1);
          ();
          ()
        done
      end);
      let v_active = ref ((~-(1))) in
      (begin
        let v_frame = ref (0) in
        while (!v_frame < 3100) do
          let v_best = ref ((~-(1))) in
          (begin
            let v_cue = ref (0) in
            while (!v_cue < 385) do
              (if ((v_start.(!v_cue) <= !v_frame) && (!v_frame < v_finish.(!v_cue))) then begin
                (if (((!v_best < 0) || (v_rank.(!v_cue) < v_rank.(!v_best))) || ((v_rank.(!v_cue) = v_rank.(!v_best)) && (v_start.(!v_cue) > v_start.(!v_best)))) then begin
                  v_best := !v_cue;
                  ()
                end else begin
                  ()
                end);
                ()
              end else begin
                ()
              end);
              ();
              v_cue := (!v_cue + 1);
              ();
              ()
            done
          end);
          (if (!v_best <> !v_active) then begin
            v_digest := ((((!v_digest * 31) + (13 * (!v_best + 1))) + !v_frame) mod 16777213);
            v_active := !v_best;
            ()
          end else begin
            ()
          end);
          ();
          v_frame := (!v_frame + 1);
          ();
          ()
        done
      end);
      ();
      v_programme := (!v_programme + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
