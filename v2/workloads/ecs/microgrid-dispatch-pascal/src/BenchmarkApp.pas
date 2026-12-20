library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_energy: array[0..3071] of LongInt;
  v_outages: array[0..3071] of LongInt;
  v_delivered: array[0..3071] of LongInt;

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
  v_site: LongInt;
  v_checksum: LongInt;
  v_tick: LongInt;
  v_bus: LongInt;
  v_cloud: LongInt;
  v_available: LongInt;
  v_connection: LongInt;
  v_exposure: LongInt;
  v_discharge: LongInt;
  v_priority: LongInt;
  generated_0: LongInt;
  v_essential: LongInt;
  v_demand: LongInt;
  v_storage: LongInt;
  v_charge: LongInt;
  v_phase: LongInt;
begin
  FillChar(v_energy, SizeOf(v_energy), 0);
  FillChar(v_outages, SizeOf(v_outages), 0);
  FillChar(v_delivered, SizeOf(v_delivered), 0);
  for v_site := 0 to (3072 - 1) do begin
    v_energy[v_site] := ((7 * v_site) mod 49);
    v_outages[v_site] := 0;
    v_delivered[v_site] := 0;
  end;
  v_checksum := 17;
  for v_tick := 0 to (72 - 1) do begin
    for v_bus := 0 to (32 - 1) do begin
      v_cloud := ((((7 * v_bus) + (29 * v_tick)) + (3 * (v_tick div 9))) mod 73);
      v_available := 0;
      for v_connection := 0 to (96 - 1) do begin
        v_site := (v_bus + (32 * v_connection));
        v_exposure := ((100 - v_cloud) - ((17 * v_site) mod 32));
        if (v_exposure > 0) then begin
          v_available := (v_available + ((((13 * v_site) mod 61) * v_exposure) div 100));
        end;
        if (v_cloud > 50) then begin
          v_discharge := v_lesser((3 + (v_site mod 11)), v_energy[v_site]);
          v_energy[v_site] := (v_energy[v_site] - v_discharge);
          v_available := (v_available + v_discharge);
        end;
      end;
      for v_priority := 0 to (2 - 1) do begin
        for v_connection := 0 to (96 - 1) do begin
          v_site := (v_bus + (32 * v_connection));
          if (((v_site div 32) mod 3) = 0) then begin
            generated_0 := 0;
          end else begin
            generated_0 := 1;
          end;
          v_essential := generated_0;
          if (v_essential = v_priority) then begin
            v_demand := ((2 + ((7 * v_site) mod 31)) + (((7 * v_tick) + v_bus) mod 12));
            v_delivered[v_site] := v_lesser(v_demand, v_available);
            if (v_delivered[v_site] < v_demand) then begin
              Inc(v_outages[v_site]);
            end;
            v_available := (v_available - v_delivered[v_site]);
          end;
        end;
      end;
      for v_connection := 0 to (96 - 1) do begin
        v_site := (v_bus + (32 * v_connection));
        v_storage := ((49 + (v_site mod 43)) - v_energy[v_site]);
        v_charge := v_lesser(v_storage, v_lesser((3 + (v_site mod 11)), v_available));
        v_energy[v_site] := (v_energy[v_site] + v_charge);
        v_available := (v_available - v_charge);
      end;
    end;
    v_phase := (17 + v_tick);
    for v_site := 0 to (3072 - 1) do begin
      v_phase := (((((31 * v_phase) + (13 * v_energy[v_site])) + (17 * v_outages[v_site])) + (7 * v_delivered[v_site])) mod 16777213);
    end;
    v_checksum := (((31 * v_checksum) + v_phase) mod 16777213);
  end;
  Exit(v_checksum);
end;

exports v_benchmark name 'benchmark';

begin
end.
