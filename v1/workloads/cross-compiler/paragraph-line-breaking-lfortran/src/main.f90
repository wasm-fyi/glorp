program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.

  integer function benchmark() result(result_value)
    integer :: word_width(0:383)
    integer :: break_fee(0:383)
    integer :: plan_cost(0:384)
    integer :: line_stop(0:383)
    integer :: digest, document, words, margin, pos, width, best, best_end, next_pos, remaining, fee
    digest = 17
    document = 0
    do while (document < 40)
      words = (300 + mod((document * 47), 85))
      margin = (92 + mod(document, 41))
      pos = 0
      do while (pos < words)
        word_width(pos) = (2 + mod((((pos * 13) + (document * 7)) + ((pos / 11) * 19)), 19))
        break_fee(pos) = mod(((pos * 19) + (document * 17)), 79)
        pos = (pos + 1)
      end do
      plan_cost(words) = 0
      pos = words
      do while (pos > 0)
        pos = (pos - 1)
        width = 0
        best = 100000000
        best_end = (pos + 1)
        next_pos = pos
        do while ((next_pos < words) .and. (width <= margin))
          width = (width + word_width(next_pos))
          if (width <= margin) then
            remaining = (margin - width)
            fee = plan_cost((next_pos + 1))
            if ((next_pos + 1) < words) then
              fee = ((fee + ((remaining * remaining) * remaining)) + break_fee(next_pos))
            end if
            if (fee < best) then
              best = fee
              best_end = (next_pos + 1)
            end if
          end if
          width = (width + 2)
          next_pos = (next_pos + 1)
        end do
        plan_cost(pos) = best
        line_stop(pos) = best_end
      end do
      digest = mix(digest, plan_cost(0))
      pos = 0
      do while (pos < words)
        next_pos = line_stop(pos)
        digest = mix(digest, (next_pos - pos))
        pos = next_pos
      end do
      document = (document + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
