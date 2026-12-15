# Lens: performance

Apply each item to the changed code paths. A finding names the path, the input size where it bites, and the cost:

- **Queries**: N+1 (a query or fetch inside a loop or per-row resolver); missing index for a new `WHERE`/`ORDER BY`/join column; `SELECT *` or unbounded result sets without pagination.
- **Algorithmic**: nested loops or repeated `find`/`includes`/`indexOf` over collections that grow; work recomputed per iteration that could be hoisted or keyed in a map.
- **I/O**: sequential awaits that could run in parallel; synchronous file or network calls on a request or UI thread; missing timeouts on outbound calls.
- **Caching**: repeated identical fetches or computations in one request or render; caches without bounds or invalidation.
- **Rendering**: components re-rendering on every parent render (unstable props, inline objects or callbacks into memoized children); derived state recomputed per render; long lists without virtualization; layout thrash from read-then-write DOM loops.
- **Bundle**: new heavy dependencies or whole-library imports on a client entry point; code that could load lazily on a route or interaction.
- **Memory**: listeners, intervals, subscriptions or observers without cleanup; unbounded growth of module-level arrays or maps.
- **Hot paths**: logging, serialization or regex compilation inside tight loops or per-request middleware.
