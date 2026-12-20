exception StopLoop
exception NextIteration

let v_scores = Array.make 49152 0
let v_ceilings = Array.make 1536 0
let v_words = Array.make 6 0
let v_topScore = Array.make 8 0
let v_topDocument = Array.make 8 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_edition = ref (0) in
    while (!v_edition < 32) do
      (begin
        let v_cell = ref (0) in
        while (!v_cell < 1536) do
          v_ceilings.(!v_cell) <- 0;
          ();
          v_cell := (!v_cell + 1);
          ();
          ()
        done
      end);
      (begin
        let v_document = ref (0) in
        while (!v_document < 1536) do
          let v_length = ref ((1 + ((((!v_document * 5) + (!v_edition * 11)) + (!v_document / 41)) mod 19))) in
          (begin
            let v_term = ref (0) in
            while (!v_term < 32) do
              let v_frequency = ref ((((((!v_document * (17 + (!v_term * 4))) + (!v_term * 43)) + (!v_edition * 37)) + ((!v_document / 17) * 11)) mod 31)) in
              let v_stored = ref ((if (!v_frequency < 15) then 0 else (!v_frequency - 14))) in
              let v_rarity = ref ((1 + (((!v_term * 13) + (!v_edition * 3)) mod 17))) in
              let v_score = ref ((((16 * !v_stored) * !v_rarity) / ((!v_stored + 3) + !v_length))) in
              let v_block = ref ((((!v_document / 32) * 32) + !v_term)) in
              v_scores.(((!v_document * 32) + !v_term)) <- !v_score;
              (if (!v_score > v_ceilings.(!v_block)) then begin
                v_ceilings.(!v_block) <- !v_score;
                ()
              end else begin
                ()
              end);
              ();
              v_term := (!v_term + 1);
              ();
              ()
            done
          end);
          ();
          v_document := (!v_document + 1);
          ();
          ()
        done
      end);
      (begin
        let v_query = ref (0) in
        while (!v_query < 82) do
          (begin
            let v_term = ref (0) in
            while (!v_term < 6) do
              v_words.(!v_term) <- (((((!v_term * 7) + (!v_query * 13)) + (!v_edition * 17)) + ((!v_query / 11) * 19)) mod 32);
              ();
              v_term := (!v_term + 1);
              ();
              ()
            done
          end);
          (begin
            let v_rank = ref (0) in
            while (!v_rank < 8) do
              v_topScore.(!v_rank) <- (~-(1));
              v_topDocument.(!v_rank) <- (~-(1));
              ();
              v_rank := (!v_rank + 1);
              ();
              ()
            done
          end);
          (begin
            let v_block = ref (0) in
            while (!v_block < 48) do
              let v_bound = ref (0) in
              (begin
                let v_term = ref (0) in
                while (!v_term < 6) do
                  v_bound := (!v_bound + v_ceilings.(((!v_block * 32) + v_words.(!v_term))));
                  ();
                  v_term := (!v_term + 1);
                  ();
                  ()
                done
              end);
              (if (!v_bound > v_topScore.(7)) then begin
                (begin
                  let v_within = ref (0) in
                  while (!v_within < 32) do
                    let v_document = ref (((!v_block * 32) + !v_within)) in
                    let v_score = ref (0) in
                    (begin
                      let v_term = ref (0) in
                      while (!v_term < 6) do
                        v_score := (!v_score + v_scores.(((!v_document * 32) + v_words.(!v_term))));
                        ();
                        v_term := (!v_term + 1);
                        ();
                        ()
                      done
                    end);
                    (if (!v_score > v_topScore.(7)) then begin
                      let v_slot = ref (7) in
                      (begin
                        while ((!v_slot > 0) && (v_topScore.((!v_slot - 1)) < !v_score)) do
                          v_topScore.(!v_slot) <- v_topScore.((!v_slot - 1));
                          v_topDocument.(!v_slot) <- v_topDocument.((!v_slot - 1));
                          v_slot := (!v_slot - 1);
                          ();
                          ()
                        done
                      end);
                      v_topScore.(!v_slot) <- !v_score;
                      v_topDocument.(!v_slot) <- !v_document;
                      ()
                    end else begin
                      ()
                    end);
                    ();
                    v_within := (!v_within + 1);
                    ();
                    ()
                  done
                end);
                ()
              end else begin
                ()
              end);
              ();
              v_block := (!v_block + 1);
              ();
              ()
            done
          end);
          (begin
            let v_rank = ref (0) in
            while (!v_rank < 8) do
              v_digest := ((((31 * !v_digest) + (13 * v_topDocument.(!v_rank))) + (17 * v_topScore.(!v_rank))) mod 16777213);
              ();
              v_rank := (!v_rank + 1);
              ();
              ()
            done
          end);
          ();
          v_query := (!v_query + 1);
          ();
          ()
        done
      end);
      ();
      v_edition := (!v_edition + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
