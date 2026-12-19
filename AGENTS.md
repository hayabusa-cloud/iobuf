# iobuf

Use `code.hybscloud.com/iobuf` to bound the number of buffers in use. Build with Go 1.27 or later on a 64-bit target.

- [Choose the storage](README.md#buffer-storage). A fixed-size array copies on `Value`. For in-place I/O, fill a `BoundedPool[[]byte]` with separate storage for each slot.
- Call `Fill` once before the first `Get`. Set the mode before sharing. In [nonblocking mode](README.md#pool-operations), `iox.ErrWouldBlock` leaves ownership unchanged.
- [Return the index](agents/return.md) once all users of the bytes have finished. A successful `Put` lets another goroutine reuse the slot immediately.

Run `go test -timeout=120s -run '^Example' -v .` from the module root. Check your caller with the only buffer still in use. [Contributor guidance](.github/instructions/copilot.instructions.md)
