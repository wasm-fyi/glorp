(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let queue_head = Array.make 16 0
let queue_tail = Array.make 16 0
let queue_next = Array.make 3456 0
let job_stock = Array.make 3456 0
let job_sheets = Array.make 3456 0
let job_duplex = Array.make 3456 0
let job_color = Array.make 3456 0
let machine_clock = Array.make 96 0
let machine_stock = Array.make 96 0
let machine_pages = Array.make 96 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let shift = ref (0) in
    while (!shift < 16) do
      let bucket = ref (0) in
      while (!bucket < 16) do
        queue_head.(!bucket) <- 0;
        queue_tail.(!bucket) <- 0;
        bucket := (!bucket + 1);
      done;
      let printer = ref (0) in
      while (!printer < 96) do
        machine_clock.(!printer) <- (((!printer * 19) + (!shift * 7)) mod 28);
        machine_stock.(!printer) <- ((!printer + !shift) mod 8);
        machine_pages.(!printer) <- 0;
        printer := (!printer + 1);
      done;
      let job = ref (0) in
      while (!job < 3456) do
        let account = ref (((((!job * 193) + ((!job / 17) * 87)) + (!shift * 497)) mod 997)) in
        let due = ref (((((!account * 311) + (!job * 53)) + (!shift * 29)) mod 480)) in
        bucket := (!due / 30);
        job_stock.(!job) <- ((!account + (!job / 11)) mod 8);
        job_sheets.(!job) <- (2 + (((!account * 71) + (!job * 59)) mod 889));
        job_duplex.(!job) <- (((!account / 7) + !job) mod 3);
        job_color.(!job) <- (((!account * 3) + (!job / 13)) mod 7);
        queue_next.(!job) <- 0;
        if (queue_head.(!bucket) = 0) then begin
          queue_head.(!bucket) <- (!job + 1);
        end else begin
          queue_next.((queue_tail.(!bucket) - 1)) <- (!job + 1);
        end;
        queue_tail.(!bucket) <- (!job + 1);
        job := (!job + 1);
      done;
      let late = ref (0) in
      let setups = ref (0) in
      let cleaning = ref (0) in
      bucket := 0;
      while (!bucket < 16) do
        let token = ref (queue_head.(!bucket)) in
        while (!token > 0) do
          job := (!token - 1);
          let sheets = ref (job_sheets.(!job)) in
          let stock = ref (job_stock.(!job)) in
          let duplex = ref (job_duplex.(!job)) in
          let color = ref (job_color.(!job)) in
          let winner = ref (0) in
          let best_end = ref (1000000) in
          let changed_stock = ref (0) in
          let service = ref (0) in
          printer := 0;
          while (!printer < 96) do
            let capabilities = ref ((!printer mod 6)) in
            if (((!color < 4) || (!capabilities > 1)) && ((!duplex < 2) || ((!capabilities mod 3) > 0))) then begin
              let setup = ref (0) in
              if (machine_stock.(!printer) <> !stock) then begin
                setup := (9 + (!stock * 2));
              end;
              let maintenance = ref (0) in
              if ((machine_pages.(!printer) / 2600) <> ((machine_pages.(!printer) + !sheets) / 2600)) then begin
                maintenance := (27 + (!capabilities * 3));
              end;
              let throughput = ref ((13 + (((!printer * 19) + (!capabilities * 23)) mod 49))) in
              if (!stock > 5) then begin
                throughput := (!throughput / 2);
              end;
              let start_time = ref (machine_clock.(!printer)) in
              let release_time = ref ((!bucket * 21)) in
              if (!start_time < !release_time) then begin
                start_time := !release_time;
              end;
              let finish = ref ((((!start_time + !setup) + !maintenance) + (((!sheets + !throughput) - 1) / !throughput))) in
              if (!finish < !best_end) then begin
                winner := !printer;
                best_end := !finish;
                changed_stock := !setup;
                service := !maintenance;
              end;
            end;
            printer := (!printer + 1);
          done;
          if (!best_end > ((!bucket + 1) * 30)) then begin
            late := (!late + (!best_end - ((!bucket + 1) * 30)));
          end;
          if (!changed_stock > 0) then begin
            setups := (!setups + 1);
          end;
          if (!service > 0) then begin
            cleaning := (!cleaning + 1);
          end;
          machine_clock.(!winner) <- !best_end;
          machine_stock.(!winner) <- !stock;
          machine_pages.(!winner) <- (machine_pages.(!winner) + !sheets);
          digest := (mix (!digest) ((!winner + (96 * (!best_end mod 113)))));
          token := queue_next.(!job);
        done;
        bucket := (!bucket + 1);
      done;
      digest := (mix (!digest) (!late));
      digest := (mix (!digest) (!setups));
      digest := (mix (!digest) (!cleaning));
      printer := 0;
      while (!printer < 96) do
        digest := (mix (!digest) (machine_pages.(!printer)));
        printer := (!printer + 1);
      done;
      shift := (!shift + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
