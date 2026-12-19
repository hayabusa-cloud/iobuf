# Returning a buffer

A successful `Get` gives one caller responsibility for the slot. Keep the pool and index together, even when only a slice of the buffer goes to an I/O operation.

- **Handing off work.** A refused handoff leaves the index with the sender. If the receiver takes over, agree which side will call `Put`. Removing a job from a queue frees a queue entry while the buffer may still be in use.
- **Waiting for I/O.** Keep the buffer until the operation releases it and the last application reader or writer finishes. A cancellation request alone leaves that work outstanding. Keep any [I/O descriptors](../README.md#vectored-io) alive for as long as the operation uses them.
- **Returning the index.** Clear any sensitive bytes before `Put`. If it returns `iox.ErrWouldBlock`, keep the index and check the return path. On success, stop using every view of the slot.

Adapt the [one-slot example](../example_test.go) to pause a consumer after it receives the buffer. A second nonblocking `Get` should fail until the consumer finishes and returns the index. Check that exactly one acquisition then succeeds.
