library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_temperature: array[0..1343] of LongInt;
  v_quantity: array[0..1343] of LongInt;
  v_age: array[0..1343] of LongInt;
  v_spoiled: array[0..1343] of LongInt;
  v_shipped: array[0..1343] of LongInt;
  v_budget: array[0..23] of LongInt;

function v_lesser(v_first: LongInt; v_second: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_lesser(v_first: LongInt; v_second: LongInt): LongInt;
var
  generated_0: LongInt;
begin
  if (v_first < v_second) then begin
    generated_0 := v_first;
  end else begin
    generated_0 := v_second;
  end;
  Exit(generated_0);
end;

function v_benchmark: LongInt; cdecl;
var
  v_room: LongInt;
  v_checksum: LongInt;
  v_tick: LongInt;
  v_depot: LongInt;
  v_digest: LongInt;
  v_desired: LongInt;
  generated_0: LongInt;
  v_need: LongInt;
  v_cooling: LongInt;
  v_waste: LongInt;
  v_outbound: LongInt;
  v_result: LongInt;
begin
  FillChar(v_temperature, SizeOf(v_temperature), 0);
  FillChar(v_quantity, SizeOf(v_quantity), 0);
  FillChar(v_age, SizeOf(v_age), 0);
  FillChar(v_spoiled, SizeOf(v_spoiled), 0);
  FillChar(v_shipped, SizeOf(v_shipped), 0);
  FillChar(v_budget, SizeOf(v_budget), 0);
  for v_room := 0 to (1344 - 1) do begin
    v_temperature[v_room] := (10 + ((11 * v_room) mod 21));
    v_quantity[v_room] := (30 + ((19 * v_room) mod 65));
    v_age[v_room] := (v_room mod 7);
    v_spoiled[v_room] := 0;
    v_shipped[v_room] := 0;
  end;
  v_checksum := 17;
  for v_tick := 0 to (72 - 1) do begin
    for v_depot := 0 to (24 - 1) do begin
      v_budget[v_depot] := (130 + (((37 * v_depot) + (29 * v_tick)) mod 613));
    end;
    v_digest := (17 + v_tick);
    for v_room := 0 to (1344 - 1) do begin
      v_depot := (v_room mod 24);
      v_desired := (11 + (v_room mod 13));
      v_temperature[v_room] := (v_temperature[v_room] + (((((17 * v_depot) + (11 * v_tick)) + v_quantity[v_room]) mod 15) + (v_quantity[v_room] div 24)));
      if (v_temperature[v_room] > v_desired) then begin
        generated_0 := (v_temperature[v_room] - v_desired);
      end else begin
        generated_0 := 0;
      end;
      v_need := generated_0;
      v_cooling := v_lesser(v_need, v_lesser(17, v_budget[v_depot]));
      v_budget[v_depot] := (v_budget[v_depot] - v_cooling);
      v_temperature[v_room] := (v_temperature[v_room] - v_cooling);
      Inc(v_age[v_room]);
      if ((v_temperature[v_room] > 30) and (v_age[v_room] > 4)) then begin
        v_waste := v_lesser((1 + ((v_temperature[v_room] - 28) div 2)), v_quantity[v_room]);
        v_quantity[v_room] := (v_quantity[v_room] - v_waste);
        v_spoiled[v_room] := (v_spoiled[v_room] + v_waste);
      end;
      if (((v_depot + v_age[v_room]) mod 7) = 0) then begin
        v_outbound := v_lesser((((7 * v_tick) + (11 * v_depot)) mod 29), v_quantity[v_room]);
        v_quantity[v_room] := (v_quantity[v_room] - v_outbound);
        v_shipped[v_room] := (v_shipped[v_room] + v_outbound);
      end;
      if (v_quantity[v_room] < 12) then begin
        v_quantity[v_room] := (30 + (((13 * v_depot) + (17 * v_tick)) mod 65));
        v_age[v_room] := 0;
      end;
      v_result := ((((v_temperature[v_room] + (3 * v_quantity[v_room])) + (7 * v_spoiled[v_room])) + (13 * v_shipped[v_room])) + v_cooling);
      v_digest := (((31 * v_digest) + v_result) mod 16777213);
    end;
    for v_depot := 0 to (24 - 1) do begin
      v_digest := (((31 * v_digest) + v_budget[v_depot]) mod 16777213);
    end;
    v_checksum := (((31 * v_checksum) + v_digest) mod 16777213);
  end;
  Exit(v_checksum);
end;

exports v_benchmark name 'benchmark';

begin
end.
