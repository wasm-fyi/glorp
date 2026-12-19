program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Builds compressed adjacency for eight site crawls and computes fixed-point link rank.

  integer function benchmark() result(result_value)
    integer :: offsets(0:768)
    integer :: links(0:6911)
    integer :: rank_scores(0:767)
    integer :: next_scores(0:767)
    integer :: digest, crawl, page, used, degree, j, neighbor, round, dangling, edge_end, share
    digest = 17
    crawl = 0
    do while (crawl < 8)
      page = 0
      used = 0
      do while (page < 768)
        offsets(page) = used
        degree = mod((((page * 7) + (page / 11)) + (crawl * 3)), 10)
        j = 0
        do while (j < degree)
          neighbor = mod(((((page * 13) + ((j * j) * 31)) + (j * (crawl + 47))) + (crawl * 11)), 768)
          if (j < 3) then
            neighbor = (((page / 24) * 24) + mod((((page * 7) + (j * 5)) + crawl), 24))
          end if
          links(used) = neighbor
          used = (used + 1)
          j = (j + 1)
        end do
        rank_scores(page) = 10000
        page = (page + 1)
      end do
      offsets(768) = used
      round = 0
      do while (round < 36)
        dangling = 0
        page = 0
        do while (page < 768)
          next_scores(page) = 0
          page = (page + 1)
        end do
        page = 0
        do while (page < 768)
          j = offsets(page)
          edge_end = offsets((page + 1))
          if (j == edge_end) then
            dangling = (dangling + rank_scores(page))
          else
            share = (rank_scores(page) / (edge_end - j))
            do while (j < edge_end)
              neighbor = links(j)
              next_scores(neighbor) = (next_scores(neighbor) + share)
              j = (j + 1)
            end do
          end if
          page = (page + 1)
        end do
        page = 0
        do while (page < 768)
          rank_scores(page) = (1300 + (((next_scores(page) + (dangling / 768)) * 87) / 100))
          page = (page + 1)
        end do
        digest = mix(digest, dangling)
        round = (round + 1)
      end do
      page = 0
      do while (page < 768)
        digest = mix(digest, rank_scores(page))
        page = (page + 1)
      end do
      crawl = (crawl + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
