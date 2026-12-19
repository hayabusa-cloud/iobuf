# iobuf

[![Go Reference](https://pkg.go.dev/badge/code.hybscloud.com/iobuf.svg)](https://pkg.go.dev/code.hybscloud.com/iobuf)
[![Benchmarks](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml/badge.svg)](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml)
[![Codecov](https://codecov.io/gh/hayabusa-cloud/iobuf/graph/badge.svg)](https://codecov.io/gh/hayabusa-cloud/iobuf)
[![License: MIT](https://img.shields.io/badge/License-MIT.svg)](LICENSE)

Go 向けの固定容量バッファプール、アラインメントを指定できるメモリ割り当て、ベクトル I/O。

[English](README.md) | [简体中文](README.zh-CN.md) | [Español](README.es.md) | **日本語** | [Français](README.fr.md)

## 概要

`iobuf` を使うと、決まった数のバッファを複数の goroutine で共有し、繰り返し利用できます。`Get` が成功すると、スロットが 1 つ確保され、そのインデックスが返ります。バッファに対するすべての読み書きと I/O 操作が終わるまで、インデックスを保持してください。`Put` が成功すると、そのスロットを再び利用できます。

スロットが 1 つしかない場合、最初の呼び出し元がバッファを保持している間にノンブロッキングモードで再度 `Get` を呼ぶと、`iox.ErrWouldBlock` が返ります。インデックスを返却すると次の `Get` は成功し、バッファには `ping` が残っています。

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

## インストール

64 ビット環境と Go 1.27 以降が必要です。

```sh
go get code.hybscloud.com/iobuf
```

## プールの操作

[`NewBoundedPool[T]`](bounded_pool.go) は指定した容量を 2 のべき乗に切り上げます。指定できる範囲は 1 から 2³¹ までです。実際のスロット数は `Cap()` で確認できます。最初の取得の前に `Fill` を 1 度だけ呼びます。各スロットにつき 1 回、生成関数が呼び出されます。

デフォルトでは、`Get` はスロットが空くまで、`Put` はインデックスのキューに空きができるまで待ちます。ノンブロッキングモードを使う場合は、プールを共有する前に `SetNonblock(true)` を呼びます。どちらのモードでも、複数の goroutine から `Get` と `Put` を並行して呼び出せます。

| 呼び出し | 成功時 | `iox.ErrWouldBlock` |
|---|---|---|
| `Get()` | 返されたインデックスでスロットにアクセスします。 | 空きがありません。戻り値のインデックスは使わず、後で再試行します。 |
| `Put(idx)` | スロットとそのバイト列を参照するすべてのビューの使用を終えます。 | キューが満杯です。インデックスは引き続き呼び出し元が保持します。 |

インデックスは取得するたびに元のプールへ 1 度だけ返却します。返却に失敗したら、再試行する前に誰が返却を担当するか確認してください。プールは所有者を追跡せず、データも消去しません。所有権の受け渡しと非同期 I/O については[バッファの返却](agents/return.md)を参照してください。

## バッファの格納方法

### スライスと配列

`Value` は格納した要素を値として返します。`BoundedPool[[]byte]` では、スライスがスロットのバイト列を共有します。`Fill` でスロットごとに独立した領域を確保してください。スライスを介した書き込みは格納済みのバイト列に反映されます。スライスの長さの変更やスライス自体の差し替えを保存するには `SetValue` を使います。

固定長のバッファ型は配列です。手元の `SmallBuffer` を変更しても、`SetValue` で配列を書き戻すまでスロットの内容は変わりません。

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

`*BoundedPool[T]` は [`Pool[int]`](pool.go) を実装します。`T` が次の 12 種類の固定長バッファ型のいずれかなら、`IndirectPool[T]` も実装します。

### バッファのサイズ

[バッファ型](buffers.go)は 12 段階あり、サイズは 1 段階ごとに 4 倍になります。各プールのコンストラクタには容量を渡します。初期化には `pool.Fill(iobuf.NewSmallBuffer)` のように、対応する生成関数を使います。

| 配列型 | サイズ | プールのコンストラクタ |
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

`TierBySize(n)` は `n` バイトを格納できる最小のサイズ区分を選び、`BufferSizeFor(n)` はそのバイト数を返します。どちらも Titan が上限なので、128 MiB を超える要求は別途確認してください。サイズ区分で決まるのは配列の長さです。アラインメントはメモリの確保方法によって決まります。

### コピーとビュー

`ArrayFromSlice` は指定したバイトオフセットから配列を 1 つコピーします。`SliceOfArray` は同じ領域を配列のスライスとして参照します。オフセットには 0 以上の値を指定し、そこからすべての配列が収まる領域を確保してください。ビューには少なくとも 1 つの配列が必要です。

```go
data := make([]byte, 2*iobuf.BufferSizePico)
first := iobuf.ArrayFromSlice[iobuf.PicoBuffer](data, 0)
blocks := iobuf.SliceOfArray[iobuf.PicoBuffer](data, 0, 2)
blocks[0][0] = 7
fmt.Println(data[0], first[0]) // 7 0
```

## メモリのアラインメント

`AlignedMem(size, alignment)` はバイトスライスの先頭を指定の境界に揃えます。`AlignedMemBlock()` はサイズとアラインメントの両方に `PageSize` を使います。デフォルトは 4096 バイトで、初期化時に `SetPageSize` で変更できます。

`AlignedMemBlocks(n, pageSize)` は一度に確保した領域を、先頭を揃えた `pageSize` バイトのブロック `n` 個に分割します。次の例では 2 つのブロックを 1 回のベクトル I/O に使います。

```go
blocks := iobuf.AlignedMemBlocks(2, 4096)
vec := iobuf.IoVecFromBytesSlice(blocks)
fmt.Println(len(vec), vec[0].Len, vec[1].Len) // 2 4096 4096
```

`CacheLineAlignedMem` と `CacheLineAlignedMemBlocks` は `CacheLineSize` を使います。arm64 では 128 バイト、その他の対応アーキテクチャでは 64 バイトです。各スライスの領域を個別に確保するには `NewBuffers(n, size)` を使います。

## ベクトル I/O

[`IoVecFrom`](iovec.go) はバイト列をコピーせずに、配列ごとに記述子を 1 つ作ります。`IoVecFromBytesSlice` は各スライスの現在の長さを使います。`IoVecFromRegisteredBuffers` は 128 KiB の `RegisterBuffer` 配列を扱います。

```go
buffers := make([]iobuf.SmallBuffer, 2)
vec := iobuf.IoVecFrom(buffers)
addr, n := iobuf.IoVecAddrLen(vec)
fmt.Println(addr != 0, n, vec[0].Len) // true 2 2048

buffers[0][0] = 7
fmt.Println(*vec[0].Base) // 7
```

`IoVecAddrLen` は最初の記述子のアドレスと記述子数を返します。ベクトルが空の場合は `(0, 0)` を返します。`uintptr` だけではメモリの回収を防げません。操作がベクトルとバッファを使い終えるまで、両方への参照を保持し、アドレスが変わらないようにしてください。

## キューの進行保証

プールは複数の生産者と消費者に対応したロックフリーキューで空きインデックスを管理します。各 64 ビットのエントリには周回番号と、インデックスまたは空きを示す印が入ります。比較交換が成功した時点でインデックスが移ります。呼び出し元がカーソルを進める前に停止しても、別の呼び出し元が代わりに進められます。

どちらのモードも競合時の再試行に `spin.Wait` を使います。他の呼び出しが進む間も、個々の呼び出しは再試行を繰り返すことがあります。空または満杯のキューの状態が変わるまで `iox.Backoff` で待つのはブロッキングモードだけです。

キューのカーソルは 32 ビットです。操作が保存したカーソル値を使い終えるまでに、同じ方向に完了する受け渡しの回数は 2³¹ 回未満である必要があります。この制約は保存した値ごとに適用されます。プール全体ではそれ以上の受け渡しが可能です。

[有界キューのモデル](spec/BoundedPool.tla) · [プールのベンチマーク](BENCHMARKS.md) · [Go の使用例](example_test.go)

## 参考文献

- Adam Morrison and Yehuda Afek. [Fast Concurrent Queues for x86 Processors](https://doi.org/10.1145/2442516.2442527). PPoPP 2013.
- Ruslan Nikolaev. [A Scalable, Portable, and Memory-Efficient Lock-Free FIFO Queue](https://arxiv.org/abs/1908.04511). DISC 2019.
- Nikita Koval and Vitaly Aksenov. [Restricted Memory-Friendly Lock-Free Bounded Queues](https://doi.org/10.1145/3332466.3374508). PPoPP 2020.
- Ruslan Nikolaev and Binoy Ravindran. [wCQ: A Fast Wait-Free Queue with Bounded Memory Usage](https://arxiv.org/abs/2201.02179). SPAA 2022.
- Vitaly Aksenov, Nikita Koval, Petr Kuznetsov, and Anton Paramonov. [Memory Bounds for Concurrent Bounded Queues](https://arxiv.org/abs/2104.15003). PPoPP 2024.
- Alexandre Denis and Charles Goedefroit. [NBLFQ: A Lock-Free MPMC Queue Optimized for Low Contention](https://inria.hal.science/hal-04851700/file/article-final.pdf). IPDPS 2025.

## ライセンス

[MIT](LICENSE)

©2025 [Hayabusa Cloud Co., Ltd.](https://code.hybscloud.com)
