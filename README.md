# iobuf

[![Go Reference](https://pkg.go.dev/badge/code.hybscloud.com/iobuf.svg)](https://pkg.go.dev/code.hybscloud.com/iobuf)
[![Benchmarks](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml/badge.svg)](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml)
[![Codecov](https://codecov.io/gh/hayabusa-cloud/iobuf/graph/badge.svg)](https://codecov.io/gh/hayabusa-cloud/iobuf)
[![License: MIT](https://img.shields.io/badge/License-MIT.svg)](LICENSE)

Bounded buffer pools, aligned memory, and scatter/gather I/O for Go.

**English** | [简体中文](README.zh-CN.md) | [Español](README.es.md) | [日本語](README.ja.md) | [Français](README.fr.md)

## Overview

`iobuf` lets goroutines share a fixed set of reusable buffers. A successful `Get` reserves a slot and returns its index. Keep that index until every reader, writer, and I/O operation has finished with the buffer. A successful `Put` makes the slot available again.

With one slot, a second nonblocking `Get` returns `iox.ErrWouldBlock` while the first caller holds the buffer. Once the caller returns the index, the next `Get` succeeds. The bytes still contain `ping`.

```go
pool := iobuf.NewBoundedPool[[]byte](1)
pool.Fill(func() []byte { return make([]byte, iobuf.BufferSizeSmall) })
pool.SetNonblock(true)

idx, err := pool.Get()
if err != nil {
	panic(err)
}
buf := pool.Value(idx)
copy(buf, "ping")

_, err = pool.Get()
fmt.Println(iox.IsWouldBlock(err)) // true
if err := pool.Put(idx); err != nil {
	panic(err)
}

next, err := pool.Get()
if err != nil {
	panic(err)
}
fmt.Println(next == idx, string(pool.Value(next)[:4])) // true ping
fmt.Println(pool.Put(next))                            // <nil>
```

## Installation

Use Go 1.27 or later on a 64-bit system.

```sh
go get code.hybscloud.com/iobuf
```

## Pool operations

[`NewBoundedPool[T]`](bounded_pool.go) rounds the requested capacity up to a power of two. The valid range is 1 through 2³¹. `Cap()` reports the number of slots. Call `Fill` once before the first acquisition. It calls the factory once per slot.

By default, `Get` waits for a free slot and `Put` waits for room in the index queue. For nonblocking calls, use `SetNonblock(true)` before sharing the pool. In either mode, multiple goroutines can call `Get` and `Put` concurrently.

| Call | Success | `iox.ErrWouldBlock` |
|---|---|---|
| `Get()` | Use the returned index to access the slot. | No slot was available. Ignore the index and retry later. |
| `Put(idx)` | Stop using the slot and all views of its bytes. | The index queue was full. You still own the index. |

Return each acquired index to the same pool exactly once. If a return fails, check which caller is responsible for it before retrying. The pool does not track owners or clear the bytes. See [returning a buffer](agents/return.md) for handoffs and asynchronous I/O.

## Buffer storage

### Slices and arrays

`Value` returns the stored item by value. With `BoundedPool[[]byte]`, each slice shares the bytes of its slot. Allocate separate storage for each slot in `Fill`. Writes through the slice change the stored bytes. Use `SetValue` to store a new length or replace the slice.

The fixed-size buffer types are arrays. Changing a local `SmallBuffer` leaves the slot unchanged until `SetValue` copies the array back.

```go
pool := iobuf.NewSmallBufferPool(1)
pool.Fill(iobuf.NewSmallBuffer)
idx, err := pool.Get()
if err != nil {
	panic(err)
}

buf := pool.Value(idx)
buf[0] = 7
fmt.Println(pool.Value(idx)[0]) // 0
pool.SetValue(idx, buf)
fmt.Println(pool.Value(idx)[0]) // 7
fmt.Println(pool.Put(idx))      // <nil>
```

`*BoundedPool[T]` implements [`Pool[int]`](pool.go). When `T` is one of the twelve fixed-size buffer types, the pool also implements `IndirectPool[T]`.

### Buffer tiers

The twelve [buffer types](buffers.go) increase in size by a factor of four. Each pool constructor takes a capacity. Pair it with the corresponding factory, as in `pool.Fill(iobuf.NewSmallBuffer)`.

| Array type | Size | Pool constructor |
|---|---|---|
| `PicoBuffer` | 32 B | `NewPicoBufferPool` |
| `NanoBuffer` | 128 B | `NewNanoBufferPool` |
| `MicroBuffer` | 512 B | `NewMicroBufferPool` |
| `SmallBuffer` | 2 KiB | `NewSmallBufferPool` |
| `MediumBuffer` | 8 KiB | `NewMediumBufferPool` |
| `BigBuffer` | 32 KiB | `NewBigBufferPool` |
| `LargeBuffer` | 128 KiB | `NewLargeBufferPool` |
| `GreatBuffer` | 512 KiB | `NewGreatBufferPool` |
| `HugeBuffer` | 2 MiB | `NewHugeBufferPool` |
| `VastBuffer` | 8 MiB | `NewVastBufferPool` |
| `GiantBuffer` | 32 MiB | `NewGiantBufferPool` |
| `TitanBuffer` | 128 MiB | `NewTitanBufferPool` |

`TierBySize(n)` selects the smallest tier that fits `n` bytes. `BufferSizeFor(n)` returns its size. Both stop at Titan, so check requests above 128 MiB separately. The tier specifies the length. Alignment depends on how the storage is allocated.

### Copies and views

`ArrayFromSlice` copies one array at a byte offset. `SliceOfArray` views the same storage as a slice of arrays. Supply a nonnegative offset and enough bytes for every array. The view requires at least one array.

```go
data := make([]byte, 2*iobuf.BufferSizePico)
first := iobuf.ArrayFromSlice[iobuf.PicoBuffer](data, 0)
blocks := iobuf.SliceOfArray[iobuf.PicoBuffer](data, 0, 2)
blocks[0][0] = 7
fmt.Println(data[0], first[0]) // 7 0
```

## Aligned memory

`AlignedMem(size, alignment)` aligns the start of one byte slice. `AlignedMemBlock()` uses `PageSize` for both size and alignment. It defaults to 4096 bytes. Use `SetPageSize` during initialization to change it.

`AlignedMemBlocks(n, pageSize)` divides one allocation into `n` aligned blocks of `pageSize` bytes. Here two blocks supply the two regions of a vectored I/O operation.

```go
blocks := iobuf.AlignedMemBlocks(2, 4096)
vec := iobuf.IoVecFromBytesSlice(blocks)
fmt.Println(len(vec), vec[0].Len, vec[1].Len) // 2 4096 4096
```

`CacheLineAlignedMem` and `CacheLineAlignedMemBlocks` use `CacheLineSize`, 128 bytes on arm64 and 64 elsewhere. For independently allocated byte slices, use `NewBuffers(n, size)`.

## Vectored I/O

[`IoVecFrom`](iovec.go) builds one descriptor per array without copying the bytes. `IoVecFromBytesSlice` uses each slice’s current length. `IoVecFromRegisteredBuffers` describes 128 KiB `RegisterBuffer` arrays.

```go
buffers := make([]iobuf.SmallBuffer, 2)
vec := iobuf.IoVecFrom(buffers)
addr, n := iobuf.IoVecAddrLen(vec)
fmt.Println(addr != 0, n, vec[0].Len) // true 2 2048

buffers[0][0] = 7
fmt.Println(*vec[0].Base) // 7
```

`IoVecAddrLen` returns the address of the first descriptor and the descriptor count, or `(0, 0)` for an empty vector. The `uintptr` alone cannot keep memory alive. Keep the vector and its buffers reachable at stable addresses until the operation releases them.

## Queue progress

The pool keeps free indices in a lock-free multi-producer, multi-consumer queue. Each 64-bit entry holds a round number and either an index or an empty marker. A successful compare-and-swap transfers the index. If the caller pauses before advancing the cursor, another caller can advance it.

Both modes use `spin.Wait` to retry contended updates. Individual calls can retry even as other callers make progress. Only blocking mode uses `iox.Backoff` to wait for an empty or full queue to change.

The queue uses 32-bit cursors. While an operation relies on a saved cursor, fewer than 2³¹ transfers in that direction may complete. This bound applies to each snapshot. The pool can serve more transfers over its lifetime.

[Bounded queue model](spec/BoundedPool.tla) · [Pool benchmarks](BENCHMARKS.md) · [Go examples](example_test.go)

## References

- Adam Morrison and Yehuda Afek. [Fast Concurrent Queues for x86 Processors](https://doi.org/10.1145/2442516.2442527). PPoPP 2013.
- Ruslan Nikolaev. [A Scalable, Portable, and Memory-Efficient Lock-Free FIFO Queue](https://arxiv.org/abs/1908.04511). DISC 2019.
- Nikita Koval and Vitaly Aksenov. [Restricted Memory-Friendly Lock-Free Bounded Queues](https://doi.org/10.1145/3332466.3374508). PPoPP 2020.
- Ruslan Nikolaev and Binoy Ravindran. [wCQ: A Fast Wait-Free Queue with Bounded Memory Usage](https://arxiv.org/abs/2201.02179). SPAA 2022.
- Vitaly Aksenov, Nikita Koval, Petr Kuznetsov, and Anton Paramonov. [Memory Bounds for Concurrent Bounded Queues](https://arxiv.org/abs/2104.15003). PPoPP 2024.
- Alexandre Denis and Charles Goedefroit. [NBLFQ: A Lock-Free MPMC Queue Optimized for Low Contention](https://inria.hal.science/hal-04851700/file/article-final.pdf). IPDPS 2025.

## License

[MIT](LICENSE)

©2025 [Hayabusa Cloud Co., Ltd.](https://code.hybscloud.com)
