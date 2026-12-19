# iobuf

[![Go Reference](https://pkg.go.dev/badge/code.hybscloud.com/iobuf.svg)](https://pkg.go.dev/code.hybscloud.com/iobuf)
[![Benchmarks](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml/badge.svg)](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml)
[![Codecov](https://codecov.io/gh/hayabusa-cloud/iobuf/graph/badge.svg)](https://codecov.io/gh/hayabusa-cloud/iobuf)
[![License: MIT](https://img.shields.io/badge/License-MIT.svg)](LICENSE)

Pools de búferes de capacidad fija, memoria alineada y E/S vectorial para Go.

[English](README.md) | [简体中文](README.zh-CN.md) | **Español** | [日本語](README.ja.md) | [Français](README.fr.md)

## Descripción general

Con `iobuf`, varias goroutines pueden compartir un conjunto fijo de búferes reutilizables. Cuando `Get` tiene éxito, reserva una posición y devuelve su índice. Conserva el índice hasta que hayan terminado todas las lecturas, escrituras y operaciones de E/S sobre el búfer. Una llamada correcta a `Put` deja la posición disponible de nuevo.

En un pool de una sola posición, una segunda llamada no bloqueante a `Get` devuelve `iox.ErrWouldBlock` mientras el primer usuario conserva el búfer. Al devolver el índice, la siguiente llamada a `Get` obtiene el mismo búfer, que todavía contiene `ping`.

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

## Instalación

Se requiere Go 1.27 o posterior en un sistema de 64 bits.

```sh
go get code.hybscloud.com/iobuf
```

## Operaciones del pool

[`NewBoundedPool[T]`](bounded_pool.go) redondea la capacidad solicitada hacia arriba a una potencia de dos. El intervalo válido va de 1 a 2³¹. `Cap()` indica el número real de posiciones. Llama a `Fill` una sola vez antes de la primera adquisición. El pool llama a la función de creación una vez por posición.

Por defecto, `Get` espera a que se libere una posición y `Put` espera a que haya espacio en la cola de índices. Para usar el modo no bloqueante, llama a `SetNonblock(true)` antes de compartir el pool. En ambos modos, varias goroutines pueden llamar a `Get` y `Put` de forma concurrente.

| Llamada | Si tiene éxito | `iox.ErrWouldBlock` |
|---|---|---|
| `Get()` | Usa el índice devuelto para acceder a la posición. | No había ninguna posición libre. Descarta el índice y vuelve a intentarlo más tarde. |
| `Put(idx)` | Deja de usar la posición y todas las vistas de sus bytes. | La cola de índices estaba llena. El índice sigue en tu poder. |

Devuelve cada índice al mismo pool exactamente una vez por adquisición. Si la devolución falla, comprueba a quién le corresponde devolver el índice antes de reintentar. El pool no registra quién posee cada índice ni borra los datos. Consulta [cómo devolver un búfer](agents/return.md) para los casos de transferencia entre goroutines y E/S asíncrona.

## Almacenamiento de los búferes

### Slices y arrays

`Value` devuelve por valor el elemento almacenado. En un `BoundedPool[[]byte]`, el slice comparte los bytes de la posición. Reserva memoria independiente para cada posición en `Fill`. Las escrituras a través del slice modifican los datos almacenados. Usa `SetValue` para guardar una longitud distinta o sustituir el slice.

Los búferes de tamaño fijo son arrays. Si modificas la copia local de un `SmallBuffer`, la posición conserva su contenido hasta que vuelvas a guardar el array con `SetValue`.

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

`*BoundedPool[T]` implementa [`Pool[int]`](pool.go). Cuando `T` es uno de los doce tipos de búfer de tamaño fijo, también implementa `IndirectPool[T]`.

### Tamaños de búfer

Hay doce [tipos de búfer](buffers.go). Cada nivel cuadruplica el tamaño del anterior. Cada constructor de pools recibe una capacidad. Usa la función de creación correspondiente, como en `pool.Fill(iobuf.NewSmallBuffer)`.

| Tipo de array | Tamaño | Constructor del pool |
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

`TierBySize(n)` elige el nivel más pequeño que admite `n` bytes. `BufferSizeFor(n)` devuelve su tamaño. Ambas funciones tienen como límite Titan, así que comprueba por separado las solicitudes de más de 128 MiB. El nivel determina la longitud del array. La alineación depende de cómo se reserve la memoria.

### Copias y vistas

`ArrayFromSlice` copia un array a partir de un desplazamiento en bytes. `SliceOfArray` ofrece una vista de la misma memoria como un slice de arrays. El desplazamiento debe ser no negativo y debe quedar espacio para todos los arrays. La vista requiere al menos un array.

```go
data := make([]byte, 2*iobuf.BufferSizePico)
first := iobuf.ArrayFromSlice[iobuf.PicoBuffer](data, 0)
blocks := iobuf.SliceOfArray[iobuf.PicoBuffer](data, 0, 2)
blocks[0][0] = 7
fmt.Println(data[0], first[0]) // 7 0
```

## Memoria alineada

`AlignedMem(size, alignment)` alinea el inicio de un slice de bytes. `AlignedMemBlock()` usa `PageSize` tanto para el tamaño como para la alineación. Su valor predeterminado es de 4096 bytes. Puedes cambiarlo con `SetPageSize` durante la inicialización.

`AlignedMemBlocks(n, pageSize)` divide una sola reserva de memoria en `n` bloques alineados de `pageSize` bytes. En este ejemplo, dos bloques sirven como regiones de una operación de E/S vectorial.

```go
blocks := iobuf.AlignedMemBlocks(2, 4096)
vec := iobuf.IoVecFromBytesSlice(blocks)
fmt.Println(len(vec), vec[0].Len, vec[1].Len) // 2 4096 4096
```

`CacheLineAlignedMem` y `CacheLineAlignedMemBlocks` usan `CacheLineSize`, que vale 128 bytes en arm64 y 64 en las demás arquitecturas compatibles. Para reservar cada slice por separado, usa `NewBuffers(n, size)`.

## E/S vectorial

[`IoVecFrom`](iovec.go) crea un descriptor por array sin copiar los bytes. `IoVecFromBytesSlice` usa la longitud actual de cada slice. `IoVecFromRegisteredBuffers` describe arrays `RegisterBuffer` de 128 KiB.

```go
buffers := make([]iobuf.SmallBuffer, 2)
vec := iobuf.IoVecFrom(buffers)
addr, n := iobuf.IoVecAddrLen(vec)
fmt.Println(addr != 0, n, vec[0].Len) // true 2 2048

buffers[0][0] = 7
fmt.Println(*vec[0].Base) // 7
```

`IoVecAddrLen` devuelve la dirección del primer descriptor y el número de descriptores, o `(0, 0)` si el vector está vacío. Por sí solo, un `uintptr` no impide que el recolector libere la memoria. Mantén el vector y sus búferes accesibles y en direcciones estables hasta que la operación deje de utilizarlos.

## Garantías de progreso de la cola

El pool guarda los índices libres en una cola sin bloqueos con múltiples productores y consumidores. Cada entrada de 64 bits contiene un número de vuelta y un índice o una marca de vacío. Una operación de comparación e intercambio exitosa transfiere el índice. Si la goroutine se detiene antes de avanzar el cursor, otra puede hacerlo.

Ambos modos usan `spin.Wait` para reintentar las actualizaciones en caso de contención. Una llamada puede seguir reintentándose mientras otras avanzan. Solo el modo bloqueante usa `iox.Backoff` para esperar a que la cola deje de estar vacía o llena.

La cola utiliza cursores de 32 bits. Mientras una operación dependa de una lectura del cursor, deben completarse menos de 2³¹ transferencias en ese sentido. El límite se aplica a cada lectura. El pool puede realizar más transferencias a lo largo de su vida útil.

[Modelo de la cola acotada](spec/BoundedPool.tla) · [Mediciones del pool](BENCHMARKS.md) · [Ejemplos de Go](example_test.go)

## Referencias

- Adam Morrison and Yehuda Afek. [Fast Concurrent Queues for x86 Processors](https://doi.org/10.1145/2442516.2442527). PPoPP 2013.
- Ruslan Nikolaev. [A Scalable, Portable, and Memory-Efficient Lock-Free FIFO Queue](https://arxiv.org/abs/1908.04511). DISC 2019.
- Nikita Koval and Vitaly Aksenov. [Restricted Memory-Friendly Lock-Free Bounded Queues](https://doi.org/10.1145/3332466.3374508). PPoPP 2020.
- Ruslan Nikolaev and Binoy Ravindran. [wCQ: A Fast Wait-Free Queue with Bounded Memory Usage](https://arxiv.org/abs/2201.02179). SPAA 2022.
- Vitaly Aksenov, Nikita Koval, Petr Kuznetsov, and Anton Paramonov. [Memory Bounds for Concurrent Bounded Queues](https://arxiv.org/abs/2104.15003). PPoPP 2024.
- Alexandre Denis and Charles Goedefroit. [NBLFQ: A Lock-Free MPMC Queue Optimized for Low Contention](https://inria.hal.science/hal-04851700/file/article-final.pdf). IPDPS 2025.

## Licencia

[MIT](LICENSE)

©2025 [Hayabusa Cloud Co., Ltd.](https://code.hybscloud.com)
