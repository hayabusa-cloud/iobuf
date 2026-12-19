# Maintaining iobuf

For callers, see [pool operations](../../README.md#pool-operations) and [returning a buffer](../../agents/return.md).

- Keep `Get` and `Put` allocation-free after initialization. Check both blocking and nonblocking behavior. Contended queue updates use `spin.Wait` in both modes.
- For changes to the index queue, trace a caller paused before and after the slot CAS. Check round comparisons, cursor helping, and index reuse against the [bounded model](../../spec/BoundedPool.tla) and its [configuration](../../spec/BoundedPool.cfg).
- Check byte ranges and storage lifetimes for array views, aligned blocks, and I/O descriptors. Distinguish copying an array from sharing its backing storage.

Run `go vet ./...`, `go test -timeout=120s ./...`, and `go test -timeout=120s -race ./...`. The [race build](../../race_test.go) omits selected stress and large-array tests. See [benchmarks](../../BENCHMARKS.md) for allocation and contention workloads.
