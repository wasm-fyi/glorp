(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let spectral = Array.make 576 0
let prefix_sum = Array.make 577 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let sweep = ref (0) in
    while (!sweep < 32) do
      let beam = ref (0) in
      while (!beam < 70) do
        prefix_sum.(0) <- 0;
        let bucket = ref (0) in
        while (!bucket < 576) do
          let energy = ref ((12 + ((((!bucket * 131) + (!beam * 71)) + (((!bucket / 17) * !sweep) * 13)) mod 83))) in
          let peak = ref (((((!beam * 29) + (!sweep * 43)) mod 539) + 15)) in
          let offset = ref ((!bucket - !peak)) in
          if (!offset < 0) then begin
            offset := (0 - !offset);
          end;
          if (!offset < 8) then begin
            energy := ((!energy + 340) - (!offset * 26));
          end;
          if (((((!bucket * 19) + (!beam * 17)) + (!sweep * 13)) mod 113) < 3) then begin
            energy := (!energy + 72);
          end;
          spectral.(!bucket) <- !energy;
          prefix_sum.((!bucket + 1)) <- (prefix_sum.(!bucket) + !energy);
          bucket := (!bucket + 1);
        done;
        bucket := 15;
        let in_cluster = ref (0) in
        let cluster_peak = ref (0) in
        let cluster_energy = ref (0) in
        while (!bucket < 561) do
          let window_sum = ref ((prefix_sum.((!bucket - 2)) - prefix_sum.((!bucket - 15)))) in
          window_sum := ((!window_sum + prefix_sum.((!bucket + 16))) - prefix_sum.((!bucket + 3)));
          let energy = ref (spectral.(!bucket)) in
          let signal_bin = ref (0) in
          if ((!energy * 26) > (!window_sum * 3)) then begin
            signal_bin := 1;
            if ((!in_cluster = 0) || (!energy > !cluster_energy)) then begin
              cluster_peak := !bucket;
              cluster_energy := !energy;
            end;
            in_cluster := 1;
          end;
          if ((!signal_bin = 0) && (!in_cluster = 1)) then begin
            digest := (mix (!digest) (!cluster_peak));
            digest := (mix (!digest) (!cluster_energy));
            in_cluster := 0;
          end;
          bucket := (!bucket + 1);
        done;
        if (!in_cluster = 1) then begin
          digest := (mix (!digest) (!cluster_peak));
          digest := (mix (!digest) (!cluster_energy));
        end;
        digest := (mix (!digest) (!beam));
        beam := (!beam + 1);
      done;
      sweep := (!sweep + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
