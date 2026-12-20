library BenchmarkApp;

{$mode objfpc}

var
  v_bin_counts: array[0..1024] of LongInt;
  v_inventory: array[0..3071] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_region, v_pos, v_item, v_price, v_step, v_order, v_old_price, v_new_price, v_target, v_jump, v_candidate: LongInt;
begin
  FillChar(v_bin_counts, SizeOf(v_bin_counts), 0);
  FillChar(v_inventory, SizeOf(v_inventory), 0);
    v_digest := 17;
    v_region := 0;
    while (v_region < 14) do begin
      v_pos := 0;
      while (v_pos < 1025) do begin
        v_bin_counts[v_pos] := 0;
        v_pos := (v_pos + 1);
      end;
      v_item := 0;
      while (v_item < 3072) do begin
        v_price := (1 + ((((v_item * 23) + ((v_item div 11) * 69)) + (v_region * 7)) mod 1024));
        v_inventory[v_item] := v_price;
        v_pos := v_price;
        while (v_pos <= 1024) do begin
          v_bin_counts[v_pos] := (v_bin_counts[v_pos] + 1);
          v_step := 1;
          while (((v_pos div v_step) mod 2) = 0) do begin
            v_step := (v_step * 2);
          end;
          v_pos := (v_pos + v_step);
        end;
        v_item := (v_item + 1);
      end;
      v_order := 0;
      while (v_order < 3072) do begin
        v_item := (((v_order * 19) + (v_region * 7)) mod 3072);
        v_old_price := v_inventory[v_item];
        v_new_price := (1 + ((((v_old_price * 5) + ((v_order mod 17) * 39)) + v_region) mod 1024));
        v_inventory[v_item] := v_new_price;
        v_pos := v_old_price;
        while (v_pos <= 1024) do begin
          v_bin_counts[v_pos] := (v_bin_counts[v_pos] - 1);
          v_step := 1;
          while (((v_pos div v_step) mod 2) = 0) do begin
            v_step := (v_step * 2);
          end;
          v_pos := (v_pos + v_step);
        end;
        v_pos := v_new_price;
        while (v_pos <= 1024) do begin
          v_bin_counts[v_pos] := (v_bin_counts[v_pos] + 1);
          v_step := 1;
          while (((v_pos div v_step) mod 2) = 0) do begin
            v_step := (v_step * 2);
          end;
          v_pos := (v_pos + v_step);
        end;
        if ((v_order mod 13) = 0) then begin
          v_target := (1 + (((v_order * 179) + (v_region * 7)) mod 3072));
          v_jump := 1024;
          v_pos := 0;
          while (v_jump > 0) do begin
            v_candidate := (v_pos + v_jump);
            if (v_candidate <= 1024) then begin
              if (v_bin_counts[v_candidate] < v_target) then begin
                v_target := (v_target - v_bin_counts[v_candidate]);
                v_pos := v_candidate;
              end;
            end;
            v_jump := (v_jump div 2);
          end;
          v_digest := v_mix(v_digest, (v_pos + 1));
        end;
        v_order := (v_order + 1);
      end;
      v_region := (v_region + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
