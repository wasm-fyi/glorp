program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.

  integer function benchmark() result(result_value)
    integer :: trans(0:24575)
    integer :: links(0:3071)
    integer :: lengths(0:3071)
    integer :: digest, document, i, used, last, pos, symbol, fresh, cursor, updating, edge, target, copy, query_id, origin, size, state, matched
    digest = 17
    document = 0
    do while (document < 26)
      i = 0
      do while (i < 24576)
        trans(i) = 0
        i = (i + 1)
      end do
      links(1) = 0
      lengths(1) = 0
      used = 2
      last = 1
      pos = 0
      do while (pos < 1440)
        symbol = mod((((pos * 31) + ((pos / 13) * 19)) + (document * mod(pos, 37))), 8)
        fresh = used
        used = (used + 1)
        lengths(fresh) = (lengths(last) + 1)
        cursor = last
        updating = 1
        do while ((cursor > 0) .and. (updating > 0))
          edge = ((8 * cursor) + symbol)
          if (trans(edge) == 0) then
            trans(edge) = fresh
            cursor = links(cursor)
          else
            updating = 0
          end if
        end do
        if (cursor == 0) then
          links(fresh) = 1
        else
          target = trans(((8 * cursor) + symbol))
          if ((lengths(cursor) + 1) == lengths(target)) then
            links(fresh) = target
          else
            copy = used
            used = (used + 1)
            lengths(copy) = (lengths(cursor) + 1)
            links(copy) = links(target)
            i = 0
            do while (i < 8)
              trans(((8 * copy) + i)) = trans(((8 * target) + i))
              i = (i + 1)
            end do
            updating = 1
            do while ((cursor > 0) .and. (updating > 0))
              edge = ((8 * cursor) + symbol)
              if (trans(edge) == target) then
                trans(edge) = copy
                cursor = links(cursor)
              else
                updating = 0
              end if
            end do
            links(target) = copy
            links(fresh) = copy
          end if
        end if
        last = fresh
        pos = (pos + 1)
      end do
      query_id = 0
      do while (query_id < 512)
        origin = mod(((query_id * 71) + (document * 29)), 1384)
        size = (3 + mod(((query_id * 31) + (document * 21)), 53))
        state = 1
        matched = 0
        do while ((matched < size) .and. (state > 0))
          pos = (origin + matched)
          symbol = mod((((pos * 31) + ((pos / 13) * 19)) + (document * mod(pos, 37))), 8)
          if ((mod(query_id, 3) == 0) .and. (matched == (size / 2))) then
            symbol = mod((symbol + 3), 8)
          end if
          state = trans(((8 * state) + symbol))
          if (state > 0) then
            matched = (matched + 1)
          end if
        end do
        digest = mix(digest, matched)
        query_id = (query_id + 1)
      end do
      document = (document + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
