library BenchmarkApp;

{$mode objfpc}

var
  v_electrical_load: array[0..127] of LongInt;
  v_illumination: array[0..127] of LongInt;
  v_dimming: array[0..127] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_city, v_lamp, v_step_id, v_feeder, v_consumed, v_idx, v_need, v_power: LongInt;
begin
  FillChar(v_electrical_load, SizeOf(v_electrical_load), 0);
  FillChar(v_illumination, SizeOf(v_illumination), 0);
  FillChar(v_dimming, SizeOf(v_dimming), 0);
    v_digest := 17;
    v_city := 0;
    while (v_city < 26) do begin
      v_lamp := 0;
      while (v_lamp < 128) do begin
        v_electrical_load[v_lamp] := 0;
        v_dimming[v_lamp] := 0;
        v_lamp := (v_lamp + 1);
      end;
      v_step_id := 0;
      while (v_step_id < 217) do begin
        v_lamp := 0;
        while (v_lamp < 128) do begin
          v_illumination[v_lamp] := (36 + ((((31 * v_lamp) + (13 * v_step_id)) + (79 * v_city)) mod 144));
          v_lamp := (v_lamp + 1);
        end;
        v_feeder := 0;
        while (v_feeder < 16) do begin
          v_consumed := 0;
          v_idx := 0;
          while (v_idx < 8) do begin
            v_lamp := ((8 * v_feeder) + v_idx);
            v_need := ((v_illumination[v_lamp] + v_illumination[((v_lamp + 127) mod 128)]) div 2);
            if ((v_need < 100) and (v_dimming[v_lamp] < 7) and (v_consumed < 182)) then begin
              v_dimming[v_lamp] := (v_dimming[v_lamp] + 1);
            end else if (((v_need > 110) or (v_consumed > 194)) and (v_dimming[v_lamp] > 0)) then begin
              v_dimming[v_lamp] := (v_dimming[v_lamp] - 1);
            end;
            v_power := (3 + (5 * v_dimming[v_lamp]));
            v_electrical_load[v_lamp] := (((v_electrical_load[v_lamp] * 7) + (v_power * 16)) div 8);
            v_consumed := (v_consumed + v_power);
            v_idx := (v_idx + 1);
          end;
          v_feeder := (v_feeder + 1);
        end;
        v_step_id := (v_step_id + 1);
      end;
      v_lamp := 0;
      while (v_lamp < 128) do begin
        v_digest := v_mix(v_digest, ((v_electrical_load[v_lamp] * 9) + v_dimming[v_lamp]));
        v_lamp := (v_lamp + 1);
      end;
      v_city := (v_city + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
