(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let last_time = Array.make 1536 0
let last_zone = Array.make 1536 0
let paid_today = Array.make 1536 0
let day_of_card = Array.make 1536 0
let operator_money = Array.make 12 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let trace = ref (0) in
    while (!trace < 20) do
      let card = ref (0) in
      while (!card < 1536) do
        day_of_card.(!card) <- (-(1));
        last_time.(!card) <- (-(720));
        last_zone.(!card) <- 0;
        paid_today.(!card) <- 0;
        card := (!card + 1);
      done;
      let day = ref (0) in
      while (!day < 21) do
        let operator = ref (0) in
        while (!operator < 12) do
          operator_money.(!operator) <- 0;
          operator := (!operator + 1);
        done;
        let event = ref (0) in
        let waived = ref (0) in
        while (!event < 6144) do
          let minute = ref (((!event * 15) / 64)) in
          let timepoint = ref (((!day * 1440) + !minute)) in
          let region = ref (((((!trace * 29) + (!day * 7)) + (!event / 96)) mod 37)) in
          card := ((((!event * 109) + ((!event / 13) * 37)) + (!region * 41)) mod 1536);
          operator := ((((!card * 19) + (!event / 7)) + !trace) mod 12);
          let zone = ref (((((!event / 17) + (!operator * 3)) + (!day * 5)) mod 8)) in
          let baseline = ref (((140 + (53 * !zone)) + (7 * (!operator mod 3)))) in
          let cap = ref ((850 + (45 * (!card mod 5)))) in
          if ((!card mod 11) < 4) then begin
            baseline := ((!baseline * 2) / 3);
            cap := ((!cap * 2) / 3);
          end;
          if (day_of_card.(!card) <> !day) then begin
            day_of_card.(!card) <- !day;
            paid_today.(!card) <- 0;
          end;
          let fare = ref (!baseline) in
          if ((!timepoint - last_time.(!card)) <= 87) then begin
            let upgrade = ref ((!zone - last_zone.(!card))) in
            fare := 0;
            if (!upgrade > 0) then begin
              fare := (53 * !upgrade);
            end;
            if (!fare > !baseline) then begin
              fare := !baseline;
            end;
          end;
          if ((paid_today.(!card) + !fare) > !cap) then begin
            fare := (!cap - paid_today.(!card));
          end;
          waived := ((!waived + !baseline) - !fare);
          operator_money.(!operator) <- (operator_money.(!operator) + !fare);
          paid_today.(!card) <- (paid_today.(!card) + !fare);
          last_time.(!card) <- !timepoint;
          last_zone.(!card) <- !zone;
          event := (!event + 1);
        done;
        digest := (mix (!digest) (!waived));
        operator := 0;
        while (!operator < 12) do
          digest := (mix (!digest) (operator_money.(!operator)));
          operator := (!operator + 1);
        done;
        day := (!day + 1);
      done;
      trace := (!trace + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
