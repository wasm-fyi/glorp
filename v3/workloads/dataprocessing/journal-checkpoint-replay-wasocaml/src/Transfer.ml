exception StopLoop
exception NextIteration

let v_keys = Array.make 2112 0
let v_changes = Array.make 2112 0
let v_balances = Array.make 64 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_ledger = ref (0) in
    while (!v_ledger < 41) do
      (begin
        let v_key = ref (0) in
        while (!v_key < 64) do
          v_balances.(!v_key) <- 0;
          ();
          v_key := (!v_key + 1);
          ();
          ()
        done
      end);
      (begin
        let v_event = ref (0) in
        while (!v_event < 2112) do
          v_keys.(!v_event) <- ((((!v_event * 13) + ((!v_event / 21) * 17)) + (!v_ledger * 19)) mod 64);
          v_changes.(!v_event) <- (((((!v_event * 41) + ((!v_event / 19) * 7)) + (!v_ledger * 13)) mod 79) - 37);
          ();
          v_event := (!v_event + 1);
          ();
          ()
        done
      end);
      let v_applied = ref (0) in
      (begin
        let v_query = ref (0) in
        while (!v_query < 132) do
          let v_checkpoint = ref (((((!v_query * 79) + ((!v_query / 17) * 53)) + (!v_ledger * 23)) mod 2112)) in
          (begin
            while (!v_applied < !v_checkpoint) do
              v_balances.(v_keys.(!v_applied)) <- (v_balances.(v_keys.(!v_applied)) + v_changes.(!v_applied));
              v_applied := (!v_applied + 1);
              ();
              ()
            done
          end);
          (begin
            while (!v_applied > !v_checkpoint) do
              v_applied := (!v_applied - 1);
              v_balances.(v_keys.(!v_applied)) <- (v_balances.(v_keys.(!v_applied)) - v_changes.(!v_applied));
              ();
              ()
            done
          end);
          (begin
            let v_i = ref (0) in
            while (!v_i < 8) do
              let v_key = ref (((((!v_query * 3) + (!v_i * 13)) + (!v_ledger * 7)) mod 64)) in
              v_digest := (((((!v_digest * 31) + (11 * !v_key)) + v_balances.(!v_key)) + 50000) mod 16777213);
              ();
              v_i := (!v_i + 1);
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
      v_ledger := (!v_ledger + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
