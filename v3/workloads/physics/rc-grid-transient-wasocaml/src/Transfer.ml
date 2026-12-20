exception StopLoop
exception NextIteration

let v_voltage = Array.make 156 0
let v_next_voltage = Array.make 156 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_board = ref (0) in
    while (!v_board < 53) do
      (begin
        let v_node = ref (0) in
        while (!v_node < 156) do
          v_voltage.(!v_node) <- 0;
          ();
          v_node := (!v_node + 1);
          ();
          ()
        done
      end);
      (begin
        let v_tick = ref (0) in
        while (!v_tick < 152) do
          let v_supply = ref ((if ((!v_tick mod 41) < 26) then (950 + (!v_board * 17)) else (140 + (!v_board * 3)))) in
          (begin
            let v_node = ref (0) in
            while (!v_node < 156) do
              let v_row = ref ((!v_node / 13)) in
              let v_column = ref ((!v_node mod 13)) in
              let v_nv = ref (v_voltage.(!v_node)) in
              let v_left = ref ((if (!v_column = 0) then !v_supply else v_voltage.((!v_node - 1)))) in
              let v_right = ref ((if (!v_column = 12) then 0 else v_voltage.((!v_node + 1)))) in
              let v_up = ref ((if (!v_row = 0) then !v_nv else v_voltage.((!v_node - 13)))) in
              let v_down = ref ((if (!v_row = 11) then !v_nv else v_voltage.((!v_node + 13)))) in
              let v_lateral = ref ((1 + (((!v_node * 7) + !v_board) mod 3))) in
              let v_vertical = ref ((1 + (((!v_node * 17) + (!v_board * 13)) mod 3))) in
              let v_capacitance = ref ((15 + (((!v_board * 19) + (!v_node * 5)) mod 21))) in
              let v_divisor = ref (((!v_capacitance + (2 * !v_lateral)) + (2 * !v_vertical))) in
              v_next_voltage.(!v_node) <- ((((!v_capacitance * !v_nv) + (!v_lateral * (!v_left + !v_right))) + (!v_vertical * (!v_up + !v_down))) / !v_divisor);
              ();
              v_node := (!v_node + 1);
              ();
              ()
            done
          end);
          (begin
            let v_node = ref (0) in
            while (!v_node < 156) do
              v_voltage.(!v_node) <- v_next_voltage.(!v_node);
              ();
              v_node := (!v_node + 1);
              ();
              ()
            done
          end);
          (if ((!v_tick mod 7) = 0) then begin
            let v_drop = ref ((((v_voltage.(36) + (v_voltage.(75) * 2)) + (v_voltage.(91) * 3)) + (v_voltage.(142) * 5))) in
            v_digest := ((((!v_digest * 31) + (17 * !v_drop)) + !v_tick) mod 16777213);
            ()
          end else begin
            ()
          end);
          ();
          v_tick := (!v_tick + 1);
          ();
          ()
        done
      end);
      ();
      v_board := (!v_board + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
