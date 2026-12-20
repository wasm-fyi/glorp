library BenchmarkApp;

{$mode objfpc}

var
  v_list_head: array[0..127] of LongInt;
  v_list_next: array[0..1024] of LongInt;
  v_latency: array[0..1024] of LongInt;
  v_energy: array[0..1024] of LongInt;
  v_min_energy: array[0..127] of LongInt;
  v_accepted: array[0..1024] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_scenario, v_price, v_item, v_delay, v_watts, v_can_take, v_delay_cut, v_neighbor, v_friend_delay, v_friend_watts: LongInt;
begin
  FillChar(v_list_head, SizeOf(v_list_head), 0);
  FillChar(v_list_next, SizeOf(v_list_next), 0);
  FillChar(v_latency, SizeOf(v_latency), 0);
  FillChar(v_energy, SizeOf(v_energy), 0);
  FillChar(v_min_energy, SizeOf(v_min_energy), 0);
  FillChar(v_accepted, SizeOf(v_accepted), 0);
    v_digest := 17;
    v_scenario := 0;
    while (v_scenario < 38) do begin
      v_price := 0;
      while (v_price < 128) do begin
        v_list_head[v_price] := 0;
        v_min_energy[v_price] := 256;
        v_price := (v_price + 1);
      end;
      v_item := 1;
      while (v_item <= 1024) do begin
        v_price := ((((v_item * 47) + ((v_item div 19) * 31)) + (v_scenario * 53)) mod 128);
        v_latency[v_item] := ((((v_item * 13) + ((v_item div 29) * 17)) + (v_scenario * 79)) mod 128);
        v_energy[v_item] := ((((v_item * 37) + ((v_item div 11) * 13)) + (v_scenario * 43)) mod 256);
        v_list_next[v_item] := v_list_head[v_price];
        v_list_head[v_price] := v_item;
        v_accepted[v_item] := 0;
        v_item := (v_item + 1);
      end;
      v_price := 0;
      while (v_price < 128) do begin
        v_item := v_list_head[v_price];
        while (v_item > 0) do begin
          v_delay := v_latency[v_item];
          v_watts := v_energy[v_item];
          v_can_take := 1;
          v_delay_cut := 0;
          while (v_delay_cut <= v_delay) do begin
            if (v_min_energy[v_delay_cut] <= v_watts) then begin
              v_can_take := 0;
            end;
            v_delay_cut := (v_delay_cut + 1);
          end;
          v_neighbor := v_list_head[v_price];
          while ((v_neighbor > 0) and (v_can_take > 0)) do begin
            v_friend_delay := v_latency[v_neighbor];
            v_friend_watts := v_energy[v_neighbor];
            if ((v_friend_delay <= v_delay) and (v_friend_watts <= v_watts)) then begin
              if ((v_friend_delay < v_delay) or (v_friend_watts < v_watts)) then begin
                v_can_take := 0;
              end;
            end;
            v_neighbor := v_list_next[v_neighbor];
          end;
          v_accepted[v_item] := v_can_take;
          v_item := v_list_next[v_item];
        end;
        v_item := v_list_head[v_price];
        while (v_item > 0) do begin
          v_delay := v_latency[v_item];
          v_watts := v_energy[v_item];
          if (v_watts < v_min_energy[v_delay]) then begin
            v_min_energy[v_delay] := v_watts;
          end;
          v_item := v_list_next[v_item];
        end;
        v_price := (v_price + 1);
      end;
      v_item := 1;
      while (v_item <= 1024) do begin
        if (v_accepted[v_item] = 1) then begin
          v_digest := v_mix(v_digest, v_item);
          v_digest := v_mix(v_digest, ((v_latency[v_item] * 256) + v_energy[v_item]));
        end;
        v_item := (v_item + 1);
      end;
      v_digest := v_mix(v_digest, v_scenario);
      v_scenario := (v_scenario + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
