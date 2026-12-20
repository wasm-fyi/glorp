program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Chooses playable four-part chord voicings with phrase anchors, hand-span limits, and smooth movement.

  integer function benchmark() result(result_value)
    integer :: candidate_low(0:95)
    integer :: candidate_high(0:95)
    integer :: previous_score(0:95)
    integer :: next_score(0:95)
    integer :: digest, piece, item, beat, root, quality, phrase, low, high, score, local_cost, previous, lower_jump, upper_jump, step, best
    digest = 17
    piece = 0
    do while (piece < 28)
      item = 0
      do while (item < 96)
        candidate_low(item) = 0
        candidate_high(item) = 0
        previous_score(item) = 0
        item = (item + 1)
      end do
      beat = 0
      do while (beat < 384)
        root = mod((((beat * 17) + ((beat / 5) * 3)) + (piece * 11)), 12)
        quality = mod(((beat / 7) + (piece * 11)), 4)
        phrase = mod(beat, 16)
        item = 0
        do while (item < 96)
          low = ((39 + root) + mod(((item * 7) + (piece * 11)), 25))
          high = ((low + 7) + mod(((quality * 71) + (item * 17)), 22))
          score = 1000000
          if (((high - low) <= 22) .and. (high < 92)) then
            local_cost = mod((((high / 3) + (low / 5)) + (quality * 17)), 23)
            if ((phrase == 15) .and. (mod(item, 4) /= 0)) then
              local_cost = (local_cost + 47)
            end if
            if (beat == 0) then
              score = local_cost
            else
              previous = 0
              do while (previous < 96)
                lower_jump = (low - candidate_low(previous))
                upper_jump = (high - candidate_high(previous))
                if (lower_jump < 0) then
                  lower_jump = (0 - lower_jump)
                end if
                if (upper_jump < 0) then
                  upper_jump = (0 - upper_jump)
                end if
                step = (((previous_score(previous) + (3 * lower_jump)) + (5 * upper_jump)) + local_cost)
                if (((lower_jump + upper_jump) < 21) .and. (step < score)) then
                  score = step
                end if
                previous = (previous + 1)
              end do
            end if
          end if
          next_score(item) = score
          item = (item + 1)
        end do
        best = 1000000
        item = 0
        do while (item < 96)
          candidate_low(item) = ((39 + root) + mod(((item * 7) + (piece * 11)), 25))
          candidate_high(item) = ((candidate_low(item) + 7) + mod(((quality * 71) + (item * 17)), 22))
          previous_score(item) = next_score(item)
          if (next_score(item) < best) then
            best = next_score(item)
          end if
          item = (item + 1)
        end do
        digest = mix(digest, best)
        beat = (beat + 1)
      end do
      piece = (piece + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
