///|
test "R1 negative costs and a reverse edge reroute the first augmentation" {
  let g = @flow.Graph::new(6)
  g.add_edge(0, 1, 1L, 0L) |> ignore
  g.add_edge(0, 2, 1L, 0L) |> ignore
  let ax = g.add_edge(1, 3, 1L, -9L)
  let ay = g.add_edge(1, 4, 1L, -8L)
  let bx = g.add_edge(2, 3, 1L, -8L)
  let by = g.add_edge(2, 4, 1L, 0L)
  g.add_edge(3, 5, 1L, 0L) |> ignore
  g.add_edge(4, 5, 1L, 0L) |> ignore
  let result = g.send(0, 5, 2L)
  assert_eq(result.sent, 2L)
  assert_eq([g.used(ax), g.used(ay), g.used(bx), g.used(by)], [0L, 1L, 1L, 0L])
}

///|
test "R4 insufficient capacity returns the source-side residual cut" {
  let g = @flow.Graph::new(5)
  g.add_edge(0, 1, 1L, 0L) |> ignore
  g.add_edge(0, 2, 1L, 0L) |> ignore
  g.add_edge(1, 3, 1L, 0L) |> ignore
  g.add_edge(2, 3, 1L, 0L) |> ignore
  g.add_edge(3, 4, 1L, 0L) |> ignore
  let result = g.send(0, 4, 2L)
  assert_eq(result.sent, 1L)
  assert_eq(result.reachable, [true, true, true, true, false])
}

///|
test "equal distances favor the lower node index, and flow stops at its limit" {
  let g = @flow.Graph::new(4)
  let via_2 = g.add_edge(0, 2, 4L, 0L)
  let via_1 = g.add_edge(0, 1, 4L, 0L)
  g.add_edge(1, 3, 4L, 0L) |> ignore
  g.add_edge(2, 3, 4L, 0L) |> ignore
  assert_eq(g.send(0, 3, 0L).sent, 0L)
  assert_eq(g.send(0, 3, 3L).sent, 3L)
  assert_eq(g.used(via_1), 3L)
  assert_eq(g.used(via_2), 0L)
}
