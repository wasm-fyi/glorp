library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_cargo: array[0..3071] of LongInt;
  v_destination: array[0..3071] of LongInt;
  v_urgency: array[0..3071] of LongInt;
  v_lane: array[0..3071] of LongInt;
  v_distance: array[0..3071] of LongInt;
  v_fuel: array[0..3071] of LongInt;
  v_delay: array[0..3071] of LongInt;
  v_rejects: array[0..3071] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_shipment: LongInt;
  v_checksum: LongInt;
  v_tick: LongInt;
  v_phase: LongInt;
  v_i: LongInt;
  v_consumption: LongInt;
  v_travel: LongInt;
  v_ticket: LongInt;
  v_reading: LongInt;
begin
  FillChar(v_cargo, SizeOf(v_cargo), 0);
  FillChar(v_destination, SizeOf(v_destination), 0);
  FillChar(v_urgency, SizeOf(v_urgency), 0);
  FillChar(v_lane, SizeOf(v_lane), 0);
  FillChar(v_distance, SizeOf(v_distance), 0);
  FillChar(v_fuel, SizeOf(v_fuel), 0);
  FillChar(v_delay, SizeOf(v_delay), 0);
  FillChar(v_rejects, SizeOf(v_rejects), 0);
  for v_shipment := 0 to (3072 - 1) do begin
    v_cargo[v_shipment] := (((v_shipment * 41) mod 113) + 1);
    v_destination[v_shipment] := ((v_shipment div 7) mod 12);
    v_urgency[v_shipment] := ((v_shipment div 11) mod 9);
    v_lane[v_shipment] := (v_shipment mod 12);
    v_distance[v_shipment] := ((v_shipment * 11) mod 111);
    v_fuel[v_shipment] := (83 + (v_shipment mod 79));
    v_delay[v_shipment] := (v_shipment mod 5);
    v_rejects[v_shipment] := 0;
  end;
  v_checksum := 17;
  for v_tick := 0 to (72 - 1) do begin
    v_phase := (17 + v_tick);
    for v_i := 0 to (3072 - 1) do begin
      if (v_delay[v_i] = 0) then begin
        v_consumption := ((((v_cargo[v_i] + (3 * v_lane[v_i])) + v_tick) mod 13) + 1);
        if (v_consumption > v_fuel[v_i]) then begin
          v_fuel[v_i] := (91 + (v_cargo[v_i] mod 17));
        end else begin
          v_fuel[v_i] := (v_fuel[v_i] - v_consumption);
          v_travel := ((v_distance[v_i] + v_urgency[v_i]) + 1);
          v_lane[v_i] := ((v_lane[v_i] + ((v_travel div 120) * (1 + (v_urgency[v_i] mod 3)))) mod 12);
          v_distance[v_i] := (v_travel mod 120);
        end;
      end;
      if (v_delay[v_i] <> 0) then begin
        Dec(v_delay[v_i]);
      end else begin
        if ((v_lane[v_i] = v_destination[v_i]) and (v_distance[v_i] < 16)) then begin
          v_ticket := (((v_tick + v_fuel[v_i]) + v_urgency[v_i]) mod 7);
          if (v_ticket < 2) then begin
            v_delay[v_i] := (2 + v_ticket);
            Inc(v_rejects[v_i]);
          end else begin
            v_destination[v_i] := ((v_destination[v_i] + 5) mod 12);
            v_urgency[v_i] := ((v_urgency[v_i] + 2) mod 9);
            v_cargo[v_i] := ((((v_cargo[v_i] * 11) + v_ticket) mod 113) + 1);
          end;
        end;
      end;
      v_reading := ((((v_distance[v_i] + (7 * v_lane[v_i])) + (11 * v_rejects[v_i])) + v_cargo[v_i]) + (5 * v_destination[v_i]));
      v_phase := (((31 * v_phase) + v_reading) mod 16777213);
    end;
    v_checksum := (((31 * v_checksum) + v_phase) mod 16777213);
  end;
  Exit(v_checksum);
end;

exports v_benchmark name 'benchmark';

begin
end.
