# iobuf

[![Go Reference](https://pkg.go.dev/badge/code.hybscloud.com/iobuf.svg)](https://pkg.go.dev/code.hybscloud.com/iobuf)
[![Benchmarks](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml/badge.svg)](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml)
[![Codecov](https://codecov.io/gh/hayabusa-cloud/iobuf/graph/badge.svg)](https://codecov.io/gh/hayabusa-cloud/iobuf)
[![License: MIT](https://img.shields.io/badge/License-MIT.svg)](LICENSE)

Go 语言的有界缓冲池、对齐内存与分散／聚集 I/O。

[English](README.md) | **简体中文** | [Español](README.es.md) | [日本語](README.ja.md) | [Français](README.fr.md)

## 概述

`iobuf` 让多个 goroutine 共享一组数量固定、可重复使用的缓冲区。`Get` 成功时会占用一个槽位并返回其索引。请保留该索引，直到所有读写方和 I/O 操作都不再访问这块缓冲区。`Put` 成功后，其他调用方就可以重新使用该槽位。

如果池中只有一个槽位，第一次获取后再以非阻塞方式调用 `Get`，就会收到 `iox.ErrWouldBlock`。归还索引后，再次调用 `Get` 即可成功，缓冲区中仍保留着 `ping`。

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

## 安装

需要 Go 1.27 或更高版本以及 64 位系统。

```sh
go get code.hybscloud.com/iobuf
```

## 缓冲池操作

[`NewBoundedPool[T]`](bounded_pool.go) 接受 1 到 2³¹ 之间的容量值，并向上取整到 2 的幂。`Cap()` 返回实际槽位数。首次获取前调用一次 `Fill`，它会为每个槽位调用一次工厂函数。

默认情况下，`Get` 等待空闲槽位，`Put` 等待索引队列有空间。若要使用非阻塞模式，请在共享缓冲池前调用 `SetNonblock(true)`。两种模式都允许多个 goroutine 并发调用 `Get` 和 `Put`。

| 调用 | 成功 | `iox.ErrWouldBlock` |
|---|---|---|
| `Get()` | 用返回的索引访问槽位。 | 没有可用槽位。忽略本次返回的索引，稍后重试。 |
| `Put(idx)` | 停止访问槽位及其字节的所有视图。 | 索引队列已满。调用方仍持有索引。 |

每次获取的索引都要归还给原来的池，且只能成功归还一次。若归还失败，请先确认由谁负责归还，再重试。缓冲池不会跟踪持有者，也不会清空数据。有关所有权交接和异步 I/O，请参阅[归还缓冲区](agents/return.md)。

## 缓冲区存储

### 切片与数组

`Value` 按值返回槽位中的元素。对于 `BoundedPool[[]byte]`，返回的切片与槽位共享底层字节。请在 `Fill` 中为每个槽位单独分配存储空间。通过切片写入会直接修改槽位中的数据。要保存新的切片长度或替换切片，请调用 `SetValue`。

固定大小的缓冲区类型都是数组。修改本地的 `SmallBuffer` 副本后，只有调用 `SetValue` 将数组写回，槽位中的数据才会改变。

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

`*BoundedPool[T]` 实现了 [`Pool[int]`](pool.go)。当 `T` 为以下十二种固定大小的缓冲区类型之一时，池还实现了 `IndirectPool[T]`。

### 缓冲区规格

[缓冲区类型](buffers.go)分为十二档，每一档的大小都是前一档的四倍。各缓冲池的构造函数都接受一个容量参数。初始化时使用对应的工厂函数，例如 `pool.Fill(iobuf.NewSmallBuffer)`。

| 数组类型 | 大小 | 缓冲池构造函数 |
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

`TierBySize(n)` 选择能够容纳 `n` 字节的最小规格。`BufferSizeFor(n)` 返回对应的字节数。两者的上限都是 Titan，请单独检查超过 128 MiB 的请求。规格决定数组长度，内存对齐则取决于分配方式。

### 副本与视图

`ArrayFromSlice` 从指定的字节偏移处复制一个数组。`SliceOfArray` 将同一块存储空间作为数组切片返回。偏移量必须非负，剩余空间必须足以容纳所有数组。视图至少要包含一个数组。

```go
data := make([]byte, 2*iobuf.BufferSizePico)
first := iobuf.ArrayFromSlice[iobuf.PicoBuffer](data, 0)
blocks := iobuf.SliceOfArray[iobuf.PicoBuffer](data, 0, 2)
blocks[0][0] = 7
fmt.Println(data[0], first[0]) // 7 0
```

## 内存对齐

`AlignedMem(size, alignment)` 按指定边界对齐字节切片的起始地址。`AlignedMemBlock()` 同时用 `PageSize` 指定大小和对齐边界，默认值为 4096 字节。可在初始化时调用 `SetPageSize` 修改该值。

`AlignedMemBlocks(n, pageSize)` 将一次分配的内存划分为 `n` 个对齐块，每块占 `pageSize` 字节。下面的向量 I/O 操作使用两个这样的内存块。

```go
blocks := iobuf.AlignedMemBlocks(2, 4096)
vec := iobuf.IoVecFromBytesSlice(blocks)
fmt.Println(len(vec), vec[0].Len, vec[1].Len) // 2 4096 4096
```

`CacheLineAlignedMem` 和 `CacheLineAlignedMemBlocks` 按 `CacheLineSize` 对齐。该值在 arm64 上为 128 字节，在其他支持的架构上为 64 字节。若需单独分配每个字节切片，可使用 `NewBuffers(n, size)`。

## 向量 I/O

[`IoVecFrom`](iovec.go) 为每个数组创建一个描述符，无需复制数据。`IoVecFromBytesSlice` 采用各切片的当前长度。`IoVecFromRegisteredBuffers` 用于描述大小为 128 KiB 的 `RegisterBuffer` 数组。

```go
buffers := make([]iobuf.SmallBuffer, 2)
vec := iobuf.IoVecFrom(buffers)
addr, n := iobuf.IoVecAddrLen(vec)
fmt.Println(addr != 0, n, vec[0].Len) // true 2 2048

buffers[0][0] = 7
fmt.Println(*vec[0].Base) // 7
```

`IoVecAddrLen` 返回第一个描述符的地址及描述符总数。向量为空时返回 `(0, 0)`。仅保存 `uintptr` 无法阻止垃圾回收。在 I/O 操作结束对向量和缓冲区的访问之前，请保持它们可达且地址稳定。

## 队列的进展保证

缓冲池用无锁的多生产者、多消费者队列管理空闲索引。每个 64 位条目存放轮次编号和一个索引或空标记。比较并交换成功时，索引完成移交。如果调用方在推进游标前暂停，其他调用方可以代为推进。

两种模式都用 `spin.Wait` 在竞争时重试更新。即使其他调用方在持续推进，单次调用仍可能反复重试。只有阻塞模式会用 `iox.Backoff` 等待队列脱离空或满的状态。

队列使用 32 位游标。在一次操作仍依赖某个游标快照期间，同方向成功移交索引的次数必须少于 2³¹。这一限制适用于单个快照，缓冲池在整个生命周期内可以完成更多次移交。

[有界队列模型](spec/BoundedPool.tla) · [缓冲池基准测试](BENCHMARKS.md) · [Go 示例](example_test.go)

## 参考文献

- Adam Morrison and Yehuda Afek. [Fast Concurrent Queues for x86 Processors](https://doi.org/10.1145/2442516.2442527). PPoPP 2013.
- Ruslan Nikolaev. [A Scalable, Portable, and Memory-Efficient Lock-Free FIFO Queue](https://arxiv.org/abs/1908.04511). DISC 2019.
- Nikita Koval and Vitaly Aksenov. [Restricted Memory-Friendly Lock-Free Bounded Queues](https://doi.org/10.1145/3332466.3374508). PPoPP 2020.
- Ruslan Nikolaev and Binoy Ravindran. [wCQ: A Fast Wait-Free Queue with Bounded Memory Usage](https://arxiv.org/abs/2201.02179). SPAA 2022.
- Vitaly Aksenov, Nikita Koval, Petr Kuznetsov, and Anton Paramonov. [Memory Bounds for Concurrent Bounded Queues](https://arxiv.org/abs/2104.15003). PPoPP 2024.
- Alexandre Denis and Charles Goedefroit. [NBLFQ: A Lock-Free MPMC Queue Optimized for Low Contention](https://inria.hal.science/hal-04851700/file/article-final.pdf). IPDPS 2025.

## 许可证

[MIT](LICENSE)

©2025 [Hayabusa Cloud Co., Ltd.](https://code.hybscloud.com)
