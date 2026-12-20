(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let district_energy = Array.make 72 0
let district_revenue = Array.make 72 0
let service_class = Array.make 72 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let billing_day = ref (0) in
    while (!billing_day < 24) do
      let district = ref (0) in
      while (!district < 72) do
        district_energy.(!district) <- 0;
        district_revenue.(!district) <- 0;
        service_class.(!district) <- 0;
        district := (!district + 1);
      done;
      let session = ref (0) in
      while (!session < 4096) do
        district := ((((!session * 97) + ((!session / 19) * 43)) + (!billing_day * 31)) mod 72);
        let delivered = ref ((40 + ((((!session * 97) + ((!session / 7) * 137)) + (!billing_day * 41)) mod 931))) in
        let hour = ref ((((!session * 19) + (!billing_day * 17)) mod 24)) in
        let tariff = ref ((17 + (!district mod 9))) in
        if ((!hour >= 16) && (!hour < 21)) then begin
          tariff := (!tariff + 11);
        end;
        if (((!session + (!billing_day * 7)) mod 37) = 0) then begin
          district_revenue.(!district) <- (district_revenue.(!district) - (!delivered * !tariff));
          district_energy.(!district) <- (district_energy.(!district) - !delivered);
        end else begin
          district_revenue.(!district) <- (district_revenue.(!district) + (!delivered * !tariff));
          district_energy.(!district) <- (district_energy.(!district) + !delivered);
          service_class.(!district) <- (service_class.(!district) + 1);
        end;
        session := (!session + 1);
      done;
      district := 0;
      while (!district < 72) do
        digest := (mix (!digest) ((district_energy.(!district) + 1000000)));
        digest := (mix (!digest) ((district_revenue.(!district) + 3000000)));
        digest := (mix (!digest) (service_class.(!district)));
        district := (!district + 1);
      done;
      billing_day := (!billing_day + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
