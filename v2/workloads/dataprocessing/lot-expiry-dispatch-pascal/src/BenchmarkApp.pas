library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_quantity: array[0..127] of LongInt;
  v_expiry: array[0..127] of LongInt;
  v_item: array[0..127] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_shipment: LongInt;
  v_issued: LongInt;
  v_spoiled: LongInt;
  v_day: LongInt;
  generated_0: LongInt;
  v_loads: LongInt;
  v_lane: LongInt;
  v_lot: LongInt;
  v_product: LongInt;
  v_asked: LongInt;
  v_requested: LongInt;
  v_candidate: LongInt;
  generated_1: LongInt;
  v_used: LongInt;
begin
  FillChar(v_quantity, SizeOf(v_quantity), 0);
  FillChar(v_expiry, SizeOf(v_expiry), 0);
  FillChar(v_item, SizeOf(v_item), 0);
  v_digest := 17;
  for v_shipment := 0 to (43 - 1) do begin
    v_issued := 0;
    v_spoiled := 0;
    for v_day := 0 to (76 - 1) do begin
      if ((v_day < 65) and ((v_day mod 4) <> 3)) then begin
        if (((v_day + v_shipment) mod 7) < 2) then begin
          generated_0 := 2;
        end else begin
          generated_0 := 1;
        end;
        v_loads := generated_0;
        for v_lane := 0 to (v_loads - 1) do begin
          v_quantity[v_issued] := (5 + ((((v_day * 7) + (v_lane * 13)) + (v_shipment * 3)) mod 29));
          v_expiry[v_issued] := ((v_day + 2) + ((((v_day * 11) + (v_lane * 7)) + (v_shipment * 17)) mod 12));
          v_item[v_issued] := ((((v_day * 3) + (v_lane * 7)) + v_shipment) mod 5);
          Inc(v_issued);
        end;
      end;
      for v_lot := 0 to (v_issued - 1) do begin
        if ((v_expiry[v_lot] < v_day) and (v_quantity[v_lot] > 0)) then begin
          v_spoiled := (v_spoiled + v_quantity[v_lot]);
          v_quantity[v_lot] := 0;
        end;
      end;
      v_product := ((((v_day * 3) + (v_day div 9)) + (v_shipment * 7)) mod 5);
      v_asked := (((v_day * 31) + (v_shipment * 11)) mod 23);
      v_requested := v_asked;
      while (v_requested > 0) do begin
        v_candidate := (-1);
        for v_lot := 0 to (v_issued - 1) do begin
          if ((v_item[v_lot] = v_product) and (v_quantity[v_lot] > 0)) then begin
            if ((v_candidate < 0) or (v_expiry[v_lot] < v_expiry[v_candidate])) then begin
              v_candidate := v_lot;
            end;
          end;
        end;
        if (v_candidate < 0) then begin
          Break;
        end;
        if (v_quantity[v_candidate] > v_requested) then begin
          generated_1 := v_requested;
        end else begin
          generated_1 := v_quantity[v_candidate];
        end;
        v_used := generated_1;
        v_quantity[v_candidate] := (v_quantity[v_candidate] - v_used);
        v_requested := (v_requested - v_used);
        v_digest := (((((v_digest * 31) + (7 * v_candidate)) + (v_used * 3)) + (11 * v_product)) mod 16777213);
      end;
      v_digest := (((((v_digest * 31) + (v_requested * 27)) + v_spoiled) + v_day) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
