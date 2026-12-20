(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let list_head = Array.make 128 0
let list_next = Array.make 1025 0
let latency = Array.make 1025 0
let energy = Array.make 1025 0
let min_energy = Array.make 128 0
let accepted = Array.make 1025 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let scenario = ref (0) in
    while (!scenario < 38) do
      let price = ref (0) in
      while (!price < 128) do
        list_head.(!price) <- 0;
        min_energy.(!price) <- 256;
        price := (!price + 1);
      done;
      let item = ref (1) in
      while (!item <= 1024) do
        price := ((((!item * 47) + ((!item / 19) * 31)) + (!scenario * 53)) mod 128);
        latency.(!item) <- ((((!item * 13) + ((!item / 29) * 17)) + (!scenario * 79)) mod 128);
        energy.(!item) <- ((((!item * 37) + ((!item / 11) * 13)) + (!scenario * 43)) mod 256);
        list_next.(!item) <- list_head.(!price);
        list_head.(!price) <- !item;
        accepted.(!item) <- 0;
        item := (!item + 1);
      done;
      price := 0;
      while (!price < 128) do
        item := list_head.(!price);
        while (!item > 0) do
          let delay = ref (latency.(!item)) in
          let watts = ref (energy.(!item)) in
          let can_take = ref (1) in
          let delay_cut = ref (0) in
          while (!delay_cut <= !delay) do
            if (min_energy.(!delay_cut) <= !watts) then begin
              can_take := 0;
            end;
            delay_cut := (!delay_cut + 1);
          done;
          let neighbor = ref (list_head.(!price)) in
          while ((!neighbor > 0) && (!can_take > 0)) do
            let friend_delay = ref (latency.(!neighbor)) in
            let friend_watts = ref (energy.(!neighbor)) in
            if ((!friend_delay <= !delay) && (!friend_watts <= !watts)) then begin
              if ((!friend_delay < !delay) || (!friend_watts < !watts)) then begin
                can_take := 0;
              end;
            end;
            neighbor := list_next.(!neighbor);
          done;
          accepted.(!item) <- !can_take;
          item := list_next.(!item);
        done;
        item := list_head.(!price);
        while (!item > 0) do
          let delay = ref (latency.(!item)) in
          let watts = ref (energy.(!item)) in
          if (!watts < min_energy.(!delay)) then begin
            min_energy.(!delay) <- !watts;
          end;
          item := list_next.(!item);
        done;
        price := (!price + 1);
      done;
      item := 1;
      while (!item <= 1024) do
        if (accepted.(!item) = 1) then begin
          digest := (mix (!digest) (!item));
          digest := (mix (!digest) (((latency.(!item) * 256) + energy.(!item))));
        end;
        item := (!item + 1);
      done;
      digest := (mix (!digest) (!scenario));
      scenario := (!scenario + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
