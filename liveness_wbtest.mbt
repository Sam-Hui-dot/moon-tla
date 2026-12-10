///|
test "iterative Tarjan preserves DFS order and restricts later runs to sparse seeds" {
  let n = 24000
  let adj = Array::makei(n, i => if i + 1 == n { [] } else { [(i + 1, "next")] })
  let search = SccSearch::new(n)
  let components = search.components(adj, Array::makei(n, i => i))
  assert_eq(components.length(), n)
  assert_eq(components[0], [n - 1])
  assert_eq(components[n - 1], [0])
  adj[n - 1].push((n - 2, "back"))
  assert_eq(search.components(adj, [0, n - 2, n - 1]), [[0], [n - 1, n - 2]])
}

///|
test "fairness edge lookup handles sparse and high-fanout rows" {
  let targets = Array::makei(40, i => i * 2)
  let edges : PreparedFairness = {
    kind: Strong,
    enabled: [true, true, false],
    taken_edges: [Some(targets), Some([5]), None],
  }
  assert_true(edges.took(0, 0))
  assert_true(edges.took(0, 78))
  assert_false(edges.took(0, 79))
  assert_false(edges.took(0, 1))
  assert_true(edges.took(1, 5))
  assert_false(edges.took(2, 5))
}

///|
test "fairness remains enabled when an action constraint excludes its successor" {
  let source =
    #|---- MODULE ConstrainedFairness ----
    #|VARIABLE x
    #|Init == x = 0
    #|Stay == UNCHANGED x
    #|Change == x = 0 /\ x' = 1
    #|Next == Stay \/ Change
    #|Spec == Init /\ [][Next]_x /\ WF_x(Change)
    #|ForbidChange == UNCHANGED x
    #|Reach == <>(x = 1)
    #|====
  let config = "SPECIFICATION Spec\nPROPERTY Reach\nACTION_CONSTRAINT ForbidChange"
  let result = check_spec_sources(source, config)
  assert_eq(result.status, Ok)
  assert_eq(result.distinct_states, 1)
}
