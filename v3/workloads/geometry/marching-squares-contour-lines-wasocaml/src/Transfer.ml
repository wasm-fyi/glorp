exception StopLoop
exception NextIteration

let v_heights = Array.make 2576 0
let v_cuts = Array.make 4 0

let rec p_interpolate argument_start argument_finish argument_threshold =
  let v_start = ref argument_start in
  let v_finish = ref argument_finish in
  let v_threshold = ref argument_threshold in
  let exception AppReturn of int in
  try
    (if (!v_start = !v_finish) then begin
      raise (AppReturn (0));
      ()
    end else begin
      ()
    end);
    raise (AppReturn ((((!v_threshold - !v_start) * 64) / (!v_finish - !v_start))));
    ();
    0
  with AppReturn result -> result

and p_addSegment argument_digest argument_start argument_finish argument_cell =
  let v_digest = ref argument_digest in
  let v_start = ref argument_start in
  let v_finish = ref argument_finish in
  let v_cell = ref argument_cell in
  (((((!v_digest * 31) + (!v_start * 13)) + (!v_finish * 17)) + !v_cell) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_map = ref (0) in
    while (!v_map < 39) do
      (begin
        let v_y = ref (0) in
        while (!v_y < 46) do
          (begin
            let v_x = ref (0) in
            while (!v_x < 56) do
              let v_basin = ref ((((!v_x - 20) * (!v_x - 20)) + ((!v_y - 29) * (!v_y - 29)))) in
              let v_ridge = ref (((((!v_x * 11) + (!v_y * 17)) + (!v_map * 19)) mod 61)) in
              let v_terrain = ref (((((!v_basin + (!v_y * 31)) + ((!v_x * !v_y) * 2)) + (!v_map * 29)) mod 317)) in
              v_heights.(((!v_y * 56) + !v_x)) <- ((!v_terrain - 100) + !v_ridge);
              ();
              v_x := (!v_x + 1);
              ();
              ()
            done
          end);
          ();
          v_y := (!v_y + 1);
          ();
          ()
        done
      end);
      (begin
        let v_level = ref (0) in
        while (!v_level < 7) do
          let v_threshold = ref ((((~-(24)) + (!v_level * 41)) + (!v_map mod 11))) in
          (begin
            let v_y = ref (0) in
            while (!v_y < 45) do
              (begin
                let v_x = ref (0) in
                while (!v_x < 55) do
                  let v_cell = ref (((!v_y * 56) + !v_x)) in
                  let v_topLeft = ref (v_heights.(!v_cell)) in
                  let v_topRight = ref (v_heights.((!v_cell + 1))) in
                  let v_bottomLeft = ref (v_heights.((!v_cell + 56))) in
                  let v_bottomRight = ref (v_heights.((!v_cell + 57))) in
                  let v_count = ref (0) in
                  (if ((!v_topLeft >= !v_threshold) <> (!v_topRight >= !v_threshold)) then begin
                    v_cuts.(!v_count) <- (p_interpolate (!v_topLeft) (!v_topRight) (!v_threshold));
                    v_count := (!v_count + 1);
                    ()
                  end else begin
                    ()
                  end);
                  (if ((!v_topRight >= !v_threshold) <> (!v_bottomRight >= !v_threshold)) then begin
                    v_cuts.(!v_count) <- (65 + (p_interpolate (!v_topRight) (!v_bottomRight) (!v_threshold)));
                    v_count := (!v_count + 1);
                    ()
                  end else begin
                    ()
                  end);
                  (if ((!v_bottomRight >= !v_threshold) <> (!v_bottomLeft >= !v_threshold)) then begin
                    v_cuts.(!v_count) <- (130 + (p_interpolate (!v_bottomRight) (!v_bottomLeft) (!v_threshold)));
                    v_count := (!v_count + 1);
                    ()
                  end else begin
                    ()
                  end);
                  (if ((!v_bottomLeft >= !v_threshold) <> (!v_topLeft >= !v_threshold)) then begin
                    v_cuts.(!v_count) <- (195 + (p_interpolate (!v_bottomLeft) (!v_topLeft) (!v_threshold)));
                    v_count := (!v_count + 1);
                    ()
                  end else begin
                    ()
                  end);
                  (if (!v_count = 2) then begin
                    v_digest := (p_addSegment (!v_digest) (v_cuts.(0)) (v_cuts.(1)) (!v_cell));
                    ()
                  end else begin
                    (if (!v_count = 4) then begin
                      let v_interiorHigh = ref (((((!v_topLeft + !v_topRight) + !v_bottomLeft) + !v_bottomRight) >= (4 * !v_threshold))) in
                      (if (!v_interiorHigh = (!v_topLeft >= !v_threshold)) then begin
                        v_digest := (p_addSegment (!v_digest) (v_cuts.(0)) (v_cuts.(1)) (!v_cell));
                        v_digest := (p_addSegment (!v_digest) (v_cuts.(2)) (v_cuts.(3)) (!v_cell));
                        ()
                      end else begin
                        v_digest := (p_addSegment (!v_digest) (v_cuts.(0)) (v_cuts.(3)) (!v_cell));
                        v_digest := (p_addSegment (!v_digest) (v_cuts.(1)) (v_cuts.(2)) (!v_cell));
                        ()
                      end);
                      ()
                    end else begin
                      ()
                    end);
                    ()
                  end);
                  ();
                  v_x := (!v_x + 1);
                  ();
                  ()
                done
              end);
              ();
              v_y := (!v_y + 1);
              ();
              ()
            done
          end);
          v_digest := ((((31 * !v_digest) + !v_threshold) + 100) mod 16777213);
          ();
          v_level := (!v_level + 1);
          ();
          ()
        done
      end);
      ();
      v_map := (!v_map + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
