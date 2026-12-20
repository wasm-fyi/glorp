exception StopLoop
exception NextIteration

let v_left = Array.make 112 0
let v_top = Array.make 112 0
let v_wide = Array.make 112 0
let v_high = Array.make 112 0
let v_score = Array.make 112 0

let rec p_overlap argument_a argument_b =
  let v_a = ref argument_a in
  let v_b = ref argument_b in
  let exception AppReturn of bool in
  try
    let v_lo_x = ref ((if (v_left.(!v_a) > v_left.(!v_b)) then v_left.(!v_a) else v_left.(!v_b))) in
    let v_lo_y = ref ((if (v_top.(!v_a) > v_top.(!v_b)) then v_top.(!v_a) else v_top.(!v_b))) in
    let v_edge_a = ref ((v_left.(!v_a) + v_wide.(!v_a))) in
    let v_edge_b = ref ((v_left.(!v_b) + v_wide.(!v_b))) in
    let v_hi_x = ref ((if (!v_edge_a < !v_edge_b) then !v_edge_a else !v_edge_b)) in
    let v_base_a = ref ((v_top.(!v_a) + v_high.(!v_a))) in
    let v_base_b = ref ((v_top.(!v_b) + v_high.(!v_b))) in
    let v_hi_y = ref ((if (!v_base_a < !v_base_b) then !v_base_a else !v_base_b)) in
    (if ((!v_hi_x <= !v_lo_x) || (!v_hi_y <= !v_lo_y)) then begin
      raise (AppReturn (false));
      ()
    end else begin
      ()
    end);
    let v_common = ref (((!v_hi_x - !v_lo_x) * (!v_hi_y - !v_lo_y))) in
    let v_combined = ref ((((v_wide.(!v_a) * v_high.(!v_a)) + (v_wide.(!v_b) * v_high.(!v_b))) - !v_common)) in
    raise (AppReturn (((!v_common * 5) > (2 * !v_combined))));
    ();
    false
  with AppReturn result -> result

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_frame = ref (0) in
    try
      while (!v_frame < 157) do
        (begin
          let v_candidate = ref (0) in
          while (!v_candidate < 112) do
            let v_cluster = ref ((!v_candidate mod 13)) in
            v_left.(!v_candidate) <- ((((!v_cluster * 71) + (!v_frame * 17)) mod 190) + ((!v_candidate / 13) * 2));
            v_top.(!v_candidate) <- ((((!v_cluster * 29) + (!v_frame * 41)) mod 128) + ((!v_candidate / 13) * 3));
            v_wide.(!v_candidate) <- (17 + (((!v_candidate * 11) + (!v_frame * 7)) mod 33));
            v_high.(!v_candidate) <- (15 + (((!v_candidate * 13) + (!v_frame * 17)) mod 34));
            v_score.(!v_candidate) <- (1 + ((((!v_candidate * 29) + (!v_frame * 31)) + ((!v_candidate / 11) * 19)) mod 1000));
            ();
            v_candidate := (!v_candidate + 1);
            ();
            ()
          done
        end);
        (begin
          let v_iteration_0 = ref (0) in
          try
            while (!v_iteration_0 < 112) do
              let v_winner = ref ((~-(1))) in
              let v_best = ref (0) in
              (begin
                let v_candidate = ref (0) in
                while (!v_candidate < 112) do
                  (if (v_score.(!v_candidate) > !v_best) then begin
                    v_best := v_score.(!v_candidate);
                    v_winner := !v_candidate;
                    ()
                  end else begin
                    ()
                  end);
                  ();
                  v_candidate := (!v_candidate + 1);
                  ();
                  ()
                done
              end);
              (if (!v_winner < 0) then begin
                raise StopLoop;
                ()
              end else begin
                ()
              end);
              v_digest := ((((!v_digest * 31) + (3 * !v_winner)) + (7 * !v_best)) mod 16777213);
              v_score.(!v_winner) <- 0;
              (begin
                let v_candidate = ref (0) in
                while (!v_candidate < 112) do
                  (if ((v_score.(!v_candidate) > 0) && (p_overlap (!v_winner) (!v_candidate))) then begin
                    v_score.(!v_candidate) <- 0;
                    ()
                  end else begin
                    ()
                  end);
                  ();
                  v_candidate := (!v_candidate + 1);
                  ();
                  ()
                done
              end);
              ();
              v_iteration_0 := (!v_iteration_0 + 1);
              ();
              ()
            done
          with StopLoop -> ()
        end);
        ();
        v_frame := (!v_frame + 1);
        ();
        ()
      done
    with StopLoop -> ()
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
