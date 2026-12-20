library BenchmarkApp;

{$mode objfpc}

var
  v_pool: array[0..47] of LongInt;
  v_previous_release: array[0..47] of LongInt;
  v_capacity: array[0..47] of LongInt;
  v_irrigation_shortfall: array[0..47] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_basin, v_station, v_day, v_upstream, v_storm_cycle, v_energy, v_overflow, v_inflow, v_demand, v_stored, v_reserve, v_target, v_release, v_ramp, v_remaining, v_spill, v_supply, v_allocation: LongInt;
begin
  FillChar(v_pool, SizeOf(v_pool), 0);
  FillChar(v_previous_release, SizeOf(v_previous_release), 0);
  FillChar(v_capacity, SizeOf(v_capacity), 0);
  FillChar(v_irrigation_shortfall, SizeOf(v_irrigation_shortfall), 0);
    v_digest := 17;
    v_basin := 0;
    while (v_basin < 24) do begin
      v_station := 0;
      while (v_station < 48) do begin
        v_capacity[v_station] := (11000 + (((v_station * 1717) + (v_basin * 1277)) mod 27001));
        v_pool[v_station] := ((v_capacity[v_station] * 2) div 3);
        v_previous_release[v_station] := 0;
        v_irrigation_shortfall[v_station] := 0;
        v_station := (v_station + 1);
      end;
      v_day := 0;
      while (v_day < 365) do begin
        v_upstream := 0;
        v_storm_cycle := ((((v_day * 13) + (v_day div 17)) + (v_basin * 31)) mod 97);
        v_energy := 0;
        v_overflow := 0;
        v_station := 0;
        while (v_station < 48) do begin
          v_inflow := ((((v_day * 151) + (v_station * 83)) + (v_basin * 47)) mod 989);
          if ((v_storm_cycle > 78) and ((((v_station * 19) + (v_day * 7)) mod 39) < 23)) then begin
            v_inflow := ((v_inflow + 1017) + (v_storm_cycle * 43));
          end;
          v_demand := (850 + ((((v_station * 59) + (v_basin * 173)) + (v_day * 23)) mod 2400));
          v_stored := ((v_pool[v_station] + v_upstream) + v_inflow);
          v_reserve := (v_capacity[v_station] div 7);
          v_target := (((v_stored - v_reserve) div 6) + ((v_station mod 11) * 73));
          v_release := v_target;
          v_ramp := (230 + (((v_station * 17) + (v_basin * 7)) mod 200));
          if (v_release > (v_previous_release[v_station] + v_ramp)) then begin
            v_release := (v_previous_release[v_station] + v_ramp);
          end;
          if (v_release < (v_previous_release[v_station] - v_ramp)) then begin
            v_release := (v_previous_release[v_station] - v_ramp);
          end;
          if (v_release < 0) then begin
            v_release := 0;
          end;
          if (v_release > v_stored) then begin
            v_release := v_stored;
          end;
          if (v_release > 3460) then begin
            v_release := 3460;
          end;
          v_remaining := (v_stored - v_release);
          v_spill := 0;
          if (v_remaining > v_capacity[v_station]) then begin
            v_spill := (v_remaining - v_capacity[v_station]);
            v_remaining := v_capacity[v_station];
          end;
          v_supply := (v_release + v_spill);
          if (v_supply < v_demand) then begin
            v_irrigation_shortfall[v_station] := ((v_irrigation_shortfall[v_station] + v_demand) - v_supply);
          end;
          v_allocation := v_demand;
          if (v_allocation > (v_supply div 3)) then begin
            v_allocation := (v_supply div 3);
          end;
          v_upstream := (v_supply - v_allocation);
          v_energy := (v_energy + (v_release * (12 + (v_remaining div 1024))));
          v_overflow := (v_overflow + v_spill);
          v_pool[v_station] := v_remaining;
          v_previous_release[v_station] := v_release;
          v_station := (v_station + 1);
        end;
        v_digest := v_mix(v_digest, v_energy);
        v_digest := v_mix(v_digest, v_overflow);
        v_day := (v_day + 1);
      end;
      v_station := 0;
      while (v_station < 48) do begin
        v_digest := v_mix(v_digest, v_pool[v_station]);
        v_digest := v_mix(v_digest, v_irrigation_shortfall[v_station]);
        v_station := (v_station + 1);
      end;
      v_basin := (v_basin + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
