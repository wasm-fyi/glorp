exception StopLoop
exception NextIteration

let v_head = Array.make 96 0
let v_next = Array.make 1056 0
let v_begin = Array.make 1056 0
let v_end = Array.make 1056 0
let v_stamp = Array.make 1056 0
let v_balance = Array.make 1056 0

let rec p_versionAt argument_key argument_effectiveDate argument_revision =
  let v_key = ref argument_key in
  let v_effectiveDate = ref argument_effectiveDate in
  let v_revision = ref argument_revision in
  let v_latest = ref ((~-(1))) in
  let v_version = ref (v_head.(!v_key)) in
  (begin
    while (!v_version >= 0) do
      (if (((v_stamp.(!v_version) <= !v_revision) && (v_begin.(!v_version) <= !v_effectiveDate)) && (!v_effectiveDate < v_end.(!v_version))) then begin
        (if (((!v_latest < 0) || (v_stamp.(!v_version) > v_stamp.(!v_latest))) || ((v_stamp.(!v_version) = v_stamp.(!v_latest)) && (!v_version > !v_latest))) then begin
          v_latest := !v_version;
          ()
        end else begin
          ()
        end);
        ()
      end else begin
        ()
      end);
      v_version := v_next.(!v_version);
      ();
      ()
    done
  end);
  !v_latest

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_ledger = ref (0) in
    while (!v_ledger < 41) do
      (begin
        let v_key = ref (0) in
        while (!v_key < 96) do
          v_head.(!v_key) <- (~-(1));
          ();
          v_key := (!v_key + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < 1056) do
          let v_key = ref ((((!v_i * 13) + (!v_ledger * 31)) mod 96)) in
          v_next.(!v_i) <- v_head.(!v_key);
          v_head.(!v_key) <- !v_i;
          v_begin.(!v_i) <- (((((!v_i / 96) * 31) + ((!v_i mod 29) * 11)) + (!v_ledger * 13)) mod 733);
          v_end.(!v_i) <- ((v_begin.(!v_i) + 20) + (((!v_i * 53) + (!v_ledger * 19)) mod 247));
          v_stamp.(!v_i) <- (((((!v_i / 17) * 7) + (!v_ledger * 43)) + ((!v_i mod 31) * 13)) mod 721);
          v_balance.(!v_i) <- ((((!v_i * 331) + (!v_ledger * 131)) mod 16303) - 7900);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_q = ref (0) in
        while (!v_q < 913) do
          let v_effectiveDate = ref (((((!v_q * 37) + (!v_ledger * 19)) + ((!v_q / 19) * 3)) mod 913)) in
          let v_revision = ref ((((!v_q * 61) + (!v_ledger * 131)) mod 721)) in
          let v_portfolio = ref ((((!v_q * 23) + (!v_ledger * 11)) mod 12)) in
          let v_total = ref (0) in
          let v_rows = ref (0) in
          (begin
            let v_account = ref (!v_portfolio) in
            while (!v_account < 96) do
              let v_version = ref ((p_versionAt (!v_account) (!v_effectiveDate) (!v_revision))) in
              (if (!v_version >= 0) then begin
                v_total := (!v_total + v_balance.(!v_version));
                v_rows := (!v_rows + 1);
                ()
              end else begin
                ()
              end);
              ();
              v_account := (!v_account + 12);
              ();
              ()
            done
          end);
          v_digest := ((((((!v_digest * 31) + !v_total) + 64000) + (131 * !v_rows)) + !v_effectiveDate) mod 16777213);
          ();
          v_q := (!v_q + 1);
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
