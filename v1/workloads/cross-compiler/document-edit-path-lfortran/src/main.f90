program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Weighted edit distance and edit-script reconstruction for document revisions.

  integer function benchmark() result(result_value)
    integer :: left(0:319)
    integer :: right(0:300)
    integer :: score(0:97262)
    integer :: step(0:97262)
    integer :: digest, revision, i, j, cell, subCost, best, move
    digest = 17
    revision = 0
    do while (revision < 12)
      i = 0
      do while (i < 320)
        left(i) = mod(((((i / 7) * 8191) + (i * 131)) + (revision * mod(i, 43))), 79)
        i = (i + 1)
      end do
      j = 0
      do while (j < 301)
        right(j) = left((j + ((j / 63) * 3)))
        if (mod((j + revision), 11) == 0) then
          right(j) = mod((right(j) + j), 79)
        end if
        j = (j + 1)
      end do
      i = 0
      do while (i <= 320)
        score((i * 302)) = (i * 3)
        step((i * 302)) = 1
        i = (i + 1)
      end do
      j = 0
      do while (j <= 301)
        score(j) = (j * 4)
        step(j) = 2
        j = (j + 1)
      end do
      i = 1
      do while (i <= 320)
        j = 1
        do while (j <= 301)
          cell = ((i * 302) + j)
          subCost = 6
          if (left((i - 1)) == right((j - 1))) then
            subCost = 0
          end if
          best = (score((cell - 303)) + subCost)
          move = 0
          if ((score((cell - 302)) + 3) < best) then
            best = (score((cell - 302)) + 3)
            move = 1
          end if
          if ((score((cell - 1)) + 4) < best) then
            best = (score((cell - 1)) + 4)
            move = 2
          end if
          score(cell) = best
          step(cell) = move
          j = (j + 1)
        end do
        i = (i + 1)
      end do
      i = 320
      j = 301
      digest = mix(digest, score(((i * 302) + j)))
      do while ((i /= 0) .or. (j /= 0))
        move = step(((i * 302) + j))
        digest = mix(digest, move)
        if (move /= 2) then
          i = (i - 1)
        end if
        if (move /= 1) then
          j = (j - 1)
        end if
      end do
      revision = (revision + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
