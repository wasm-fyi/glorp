exception StopLoop
exception NextIteration

let v_features = Array.make 2304 0
let v_prediction = Array.make 384 0
let v_residual = Array.make 384 0
let v_targets = Array.make 384 0
let v_bins = Array.make 32 0
let v_counts = Array.make 32 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_partition = ref (0) in
    while (!v_partition < 23) do
      (begin
        let v_row = ref (0) in
        while (!v_row < 384) do
          v_prediction.(!v_row) <- 0;
          (begin
            let v_feature = ref (0) in
            while (!v_feature < 6) do
              v_features.(((!v_row * 6) + !v_feature)) <- (((((!v_row * (17 + (!v_feature * 12))) + ((!v_row / (29 + (!v_feature * 3))) * 13)) + (!v_partition * 31)) + (!v_feature * 7)) mod 32);
              ();
              v_feature := (!v_feature + 1);
              ();
              ()
            done
          end);
          let v_temperature = ref (v_features.(((!v_row * 6) + 2))) in
          let v_inventory = ref (v_features.(((!v_row * 6) + 4))) in
          let v_season = ref (v_features.(((!v_row * 6) + 5))) in
          v_targets.(!v_row) <- (((((2 * !v_temperature) + (3 * !v_inventory)) + !v_season) + (((!v_row * 51) + (!v_partition * 13)) mod 23)) - 11);
          ();
          v_row := (!v_row + 1);
          ();
          ()
        done
      end);
      (begin
        let v_round = ref (0) in
        while (!v_round < 28) do
          let v_allResidual = ref (0) in
          (begin
            let v_row = ref (0) in
            while (!v_row < 384) do
              v_residual.(!v_row) <- (v_targets.(!v_row) - v_prediction.(!v_row));
              v_allResidual := (!v_allResidual + v_residual.(!v_row));
              ();
              v_row := (!v_row + 1);
              ();
              ()
            done
          end);
          let v_bestGain = ref ((~-(1))) in
          let v_bestColumn = ref (0) in
          let v_bestBoundary = ref (0) in
          let v_lowUpdate = ref (0) in
          let v_highUpdate = ref (0) in
          (begin
            let v_feature = ref (0) in
            while (!v_feature < 6) do
              (begin
                let v_bucket = ref (0) in
                while (!v_bucket < 32) do
                  v_bins.(!v_bucket) <- 0;
                  v_counts.(!v_bucket) <- 0;
                  ();
                  v_bucket := (!v_bucket + 1);
                  ();
                  ()
                done
              end);
              (begin
                let v_row = ref (0) in
                while (!v_row < 384) do
                  let v_bucket = ref (v_features.(((!v_row * 6) + !v_feature))) in
                  v_bins.(!v_bucket) <- (v_bins.(!v_bucket) + v_residual.(!v_row));
                  v_counts.(!v_bucket) <- (v_counts.(!v_bucket) + 1);
                  ();
                  v_row := (!v_row + 1);
                  ();
                  ()
                done
              end);
              let v_lowResidual = ref (0) in
              let v_lowCount = ref (0) in
              (begin
                let v_threshold = ref (0) in
                while (!v_threshold < 31) do
                  v_lowResidual := (!v_lowResidual + v_bins.(!v_threshold));
                  v_lowCount := (!v_lowCount + v_counts.(!v_threshold));
                  let v_highCount = ref ((384 - !v_lowCount)) in
                  (if ((!v_lowCount >= 12) && (!v_highCount >= 12)) then begin
                    let v_highResidual = ref ((!v_allResidual - !v_lowResidual)) in
                    let v_score = ref ((((!v_lowResidual * !v_lowResidual) / (!v_lowCount + 7)) + ((!v_highResidual * !v_highResidual) / (!v_highCount + 7)))) in
                    (if (!v_score > !v_bestGain) then begin
                      v_bestGain := !v_score;
                      v_bestColumn := !v_feature;
                      v_bestBoundary := !v_threshold;
                      v_lowUpdate := (!v_lowResidual / ((2 * !v_lowCount) + 7));
                      v_highUpdate := (!v_highResidual / ((2 * !v_highCount) + 7));
                      ()
                    end else begin
                      ()
                    end);
                    ()
                  end else begin
                    ()
                  end);
                  ();
                  v_threshold := (!v_threshold + 1);
                  ();
                  ()
                done
              end);
              ();
              v_feature := (!v_feature + 1);
              ();
              ()
            done
          end);
          (begin
            let v_row = ref (0) in
            while (!v_row < 384) do
              v_prediction.(!v_row) <- (v_prediction.(!v_row) + (if (v_features.(((!v_row * 6) + !v_bestColumn)) <= !v_bestBoundary) then !v_lowUpdate else !v_highUpdate));
              ();
              v_row := (!v_row + 1);
              ();
              ()
            done
          end);
          v_digest := (((((!v_digest * 31) + (!v_bestGain mod 2119)) + (!v_bestColumn * 71)) + !v_bestBoundary) mod 16777213);
          ();
          v_round := (!v_round + 1);
          ();
          ()
        done
      end);
      (begin
        let v_row = ref (0) in
        while (!v_row < 384) do
          v_digest := ((((!v_digest * 31) + 101) + v_prediction.(!v_row)) mod 16777213);
          ();
          v_row := (!v_row + 1);
          ();
          ()
        done
      end);
      ();
      v_partition := (!v_partition + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
