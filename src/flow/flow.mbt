///|
priv struct Edge {
  to : Int32
  reverse : Int32
  mut capacity : Int64
  cost : Int64
}

///|
/// Handle referencing a forward edge in a flow `Graph`.
pub struct EdgeId {
  from : Int32
  index : Int32
}

///|
/// Outcome of sending minimum-cost flow, including total flow sent and the
/// source-reachable node mask in the final residual network.
pub struct FlowResult {
  sent : Int64
  reachable : Array[Bool]
}

///|
/// Residual flow network with non-negative `Int64` capacities and bounded edge costs.
struct Graph {
  adj : Array[Array[Edge]]
}

///|
/// Construct an empty flow graph with `nodes` vertices indexed `0..<nodes`.
pub fn Graph::new(nodes : Int32) -> Graph {
  { adj: Array::makei(nodes, _ => []), }
}

///|
/// Add a forward edge. Costs are bounded by one raw tick in either direction.
/// With Int-sized node counts this bounds all shortest-path arithmetic in Int64.
pub fn Graph::add_edge(
  self : Graph,
  from : Int32,
  to : Int32,
  capacity : Int64,
  cost : Int64,
) -> EdgeId {
  if from == to || capacity < 0L || cost < -1000000L || cost > 1000000L {
    abort("invalid forward flow edge")
  }
  let index = self.adj[from].length()
  let reverse = self.adj[to].length()
  self.adj[from].push({ to, reverse, capacity, cost, })
  self.adj[to].push({ to: from, reverse: index, capacity: 0L, cost: -cost, })
  { from, index, }
}

///|
/// Return the amount of flow currently routed along forward edge `id`.
pub fn Graph::used(self : Graph, id : EdgeId) -> Int64 {
  let edge = self.adj[id.from][id.index]
  self.adj[edge.to][edge.reverse].capacity
}

///|
// Bellman–Ford initializes Johnson potentials in the presence of negative costs.
fn Graph::initial_potential(self : Graph, source : Int32) -> Array[Int64] {
  let n = self.adj.length()
  let distance = Array::make(n, @int64.MAX_VALUE)
  distance[source] = 0L
  for pass = 0; pass < n; pass = pass + 1 {
    let mut changed = false
    for u, edges in self.adj {
      if distance[u] == @int64.MAX_VALUE {
        continue
      }
      for edge in edges {
        let next = distance[u] + edge.cost
        if edge.capacity > 0L && next < distance[edge.to] {
          distance[edge.to] = next
          changed = true
        }
      }
    }
    if !changed {
      break
    }
    if pass == n - 1 {
      abort("negative cycle in flow network")
    }
  }
  distance.map(d => if d == @int64.MAX_VALUE { 0L } else { d })
}

///|
fn Graph::shortest_paths(
  self : Graph,
  source : Int32,
  potential : Array[Int64],
) -> (Array[Int64], Array[EdgeId?]) {
  let n = self.adj.length()
  let distance = Array::make(n, @int64.MAX_VALUE)
  let parent = Array::make(n, None)
  // The standard queue pops the maximum. Negating both keys favors shorter
  // distances and then lower node indices.
  let queue : @priority_queue.PriorityQueue[(Int64, Int32)] = @priority_queue.PriorityQueue([],
  )
  distance[source] = 0L
  queue.push((0L, -source))
  while queue.pop() is Some((priority, node)) {
    let u = -node
    let d = -priority
    if d != distance[u] {
      continue
    }
    for i, edge in self.adj[u] {
      if edge.capacity == 0L {
        continue
      }
      let next = d + edge.cost + potential[u] - potential[edge.to]
      if next < distance[edge.to] {
        distance[edge.to] = next
        parent[edge.to] = Some({ from: u, index: i, })
        queue.push((-next, -edge.to))
      }
    }
  }
  (distance, parent)
}

///|
/// Send up to the requested flow at minimum cost. The initial residual network
/// must have no reachable negative cycle. The graph is updated in place.
pub fn Graph::send(
  self : Graph,
  source : Int32,
  sink : Int32,
  required : Int64,
) -> FlowResult {
  if source == sink || required < 0L {
    abort("invalid flow request")
  }
  let potential = self.initial_potential(source)
  let mut sent = 0L
  while sent < required {
    let (distance, parent) = self.shortest_paths(source, potential)
    if distance[sink] == @int64.MAX_VALUE {
      break
    }
    for u, d in distance {
      if d != @int64.MAX_VALUE {
        potential[u] += d
      }
    }
    let mut amount = required - sent
    let mut u = sink
    while parent[u] is Some(id) {
      amount = amount.min(self.adj[id.from][id.index].capacity)
      u = id.from
    }
    u = sink
    while parent[u] is Some(id) {
      let edge = self.adj[id.from][id.index]
      edge.capacity -= amount
      self.adj[u][edge.reverse].capacity += amount
      u = id.from
    }
    sent += amount
  }
  { sent, reachable: self.reachable_from(source), }
}

///|
fn Graph::reachable_from(self : Graph, source : Int32) -> Array[Bool] {
  let reached = Array::make(self.adj.length(), false)
  let queue = [source]
  reached[source] = true
  for i = 0; i < queue.length(); i = i + 1 {
    for edge in self.adj[queue[i]] {
      if edge.capacity > 0L && !reached[edge.to] {
        reached[edge.to] = true
        queue.push(edge.to)
      }
    }
  }
  reached
}
