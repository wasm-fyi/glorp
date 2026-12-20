exception StopLoop
exception NextIteration

let v_supply = Array.make 192 0
let v_return_water = Array.make 192 0
let v_demand = Array.make 192 0

let rec p_mix argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((!v_digest * 31) + !v_value) mod 16777213)

and benchmark () =
  let v_digest = ref (17) in
  let v_weather = ref (0) in
  (begin
    while (!v_weather < 30) do
      let v_node = ref (0) in
      (begin
        while (!v_node < 192) do
          v_supply.(!v_node) <- 0;
          v_return_water.(!v_node) <- 0;
          v_node := (!v_node + 1);
          ();
          ()
        done
      end);
      v_node := 0;
      (begin
        while (!v_node < 192) do
          v_supply.(!v_node) <- (520 + (((13 * !v_node) + (31 * !v_weather)) mod 270));
          v_demand.(!v_node) <- (8 + (((11 * !v_node) + (5 * (!v_weather / 3))) mod 83));
          v_node := (!v_node + 1);
          ();
          ()
        done
      end);
      let v_sweep = ref (0) in
      (begin
        while (!v_sweep < 22) do
          v_node := 0;
          (begin
            while (!v_node < 192) do
              let v_inlet = ref (v_supply.(((!v_node + 191) mod 192))) in
              let v_outlet = ref (((((3 * v_supply.(!v_node)) + !v_inlet) + (4 * (780 - v_demand.(!v_node)))) / 8)) in
              v_return_water.(!v_node) <- (((3 * !v_outlet) + v_return_water.(((!v_node + 1) mod 192))) / 4);
              v_supply.(!v_node) <- !v_outlet;
              v_node := (!v_node + 1);
              ();
              ()
            done
          end);
          v_sweep := (!v_sweep + 1);
          ();
          ()
        done
      end);
      v_node := 0;
      (begin
        while (!v_node < 192) do
          v_digest := (p_mix (!v_digest) (((v_supply.(!v_node) - v_return_water.(!v_node)) + 900)));
          v_node := (!v_node + 1);
          ();
          ()
        done
      end);
      v_weather := (!v_weather + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
