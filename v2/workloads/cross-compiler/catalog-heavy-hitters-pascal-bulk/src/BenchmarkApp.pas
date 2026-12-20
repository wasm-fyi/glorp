library BenchmarkApp;

{$mode objfpc}

var
  v_keys: array[0..14] of LongInt;
  v_scores: array[0..14] of LongInt;
  v_exact: array[0..14] of LongInt;
  v_orders: array[0..19199] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_market, v_slot, v_order, v_sku, v_channel, v_vacancy, v_match_slot, v_cutoff, v_emitted, v_winner, v_count: LongInt;
begin
  FillChar(v_keys, SizeOf(v_keys), 0);
  FillChar(v_scores, SizeOf(v_scores), 0);
  FillChar(v_exact, SizeOf(v_exact), 0);
  FillChar(v_orders, SizeOf(v_orders), 0);
    v_digest := 17;
    v_market := 0;
    while (v_market < 24) do begin
      v_slot := 0;
      while (v_slot < 15) do begin
        v_keys[v_slot] := 0;
        v_scores[v_slot] := 0;
        v_exact[v_slot] := 0;
        v_slot := (v_slot + 1);
      end;
      v_order := 0;
      while (v_order < 19200) do begin
        v_sku := ((((v_order * 83) + ((v_order div 91) * 31)) + (v_market * 37)) mod 8192);
        v_channel := ((((v_order * 31) + ((v_order div 41) * 9)) + (v_market * 11)) mod 89);
        if (v_channel < 35) then begin
          v_sku := (((v_market * 11) + ((v_channel mod 3) * 79)) mod 8192);
        end else if (v_channel < 51) then begin
          v_sku := (((v_market * 13) + ((v_channel mod 5) * 7)) mod 8192);
        end;
        v_orders[v_order] := v_sku;
        v_vacancy := 15;
        v_match_slot := 15;
        v_slot := 0;
        while (v_slot < 15) do begin
          if ((v_scores[v_slot] = 0) and (v_vacancy = 15)) then begin
            v_vacancy := v_slot;
          end;
          if ((v_scores[v_slot] > 0) and (v_keys[v_slot] = v_sku)) then begin
            v_match_slot := v_slot;
          end;
          v_slot := (v_slot + 1);
        end;
        if (v_match_slot < 15) then begin
          v_scores[v_match_slot] := (v_scores[v_match_slot] + 1);
        end else if (v_vacancy < 15) then begin
          v_scores[v_vacancy] := 1;
          v_keys[v_vacancy] := v_sku;
        end else begin
          v_slot := 0;
          while (v_slot < 15) do begin
            v_scores[v_slot] := (v_scores[v_slot] - 1);
            v_slot := (v_slot + 1);
          end;
        end;
        v_order := (v_order + 1);
      end;
      v_order := 0;
      while (v_order < 19200) do begin
        v_slot := 0;
        while (v_slot < 15) do begin
          if ((v_scores[v_slot] > 0) and (v_keys[v_slot] = v_orders[v_order])) then begin
            v_exact[v_slot] := (v_exact[v_slot] + 1);
          end;
          v_slot := (v_slot + 1);
        end;
        v_order := (v_order + 1);
      end;
      v_cutoff := 0;
      v_emitted := 1;
      while (v_emitted > 0) do begin
        v_winner := 8192;
        v_count := 0;
        v_slot := 0;
        while (v_slot < 15) do begin
          if ((v_exact[v_slot] > 1200) and (v_keys[v_slot] >= v_cutoff) and (v_keys[v_slot] < v_winner)) then begin
            v_winner := v_keys[v_slot];
            v_count := v_exact[v_slot];
          end;
          v_slot := (v_slot + 1);
        end;
        if (v_winner < 8192) then begin
          v_digest := v_mix(v_digest, v_winner);
          v_digest := v_mix(v_digest, v_count);
          v_cutoff := (v_winner + 1);
        end else begin
          v_emitted := 0;
        end;
      end;
      v_digest := v_mix(v_digest, v_market);
      v_market := (v_market + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
