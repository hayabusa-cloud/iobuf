# iobuf

[![Go Reference](https://pkg.go.dev/badge/code.hybscloud.com/iobuf.svg)](https://pkg.go.dev/code.hybscloud.com/iobuf)
[![Benchmarks](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml/badge.svg)](https://github.com/hayabusa-cloud/iobuf/actions/workflows/benchmarks.yml)
[![Codecov](https://codecov.io/gh/hayabusa-cloud/iobuf/graph/badge.svg)](https://codecov.io/gh/hayabusa-cloud/iobuf)
[![License: MIT](https://img.shields.io/badge/License-MIT.svg)](LICENSE)

Pools de tampons à capacité fixe, mémoire alignée et E/S vectorielles en Go.

[English](README.md) | [简体中文](README.zh-CN.md) | [Español](README.es.md) | [日本語](README.ja.md) | **Français**

## Présentation

Avec `iobuf`, plusieurs goroutines se partagent un nombre fixe de tampons réutilisables. Quand `Get` réussit, il réserve un emplacement et renvoie son indice. Conservez cet indice jusqu’à la fin de toutes les lectures, écritures et opérations d’E/S sur le tampon. Dès que `Put` réussit, l’emplacement redevient disponible.

Dans un pool à un seul emplacement, un deuxième appel non bloquant à `Get` renvoie `iox.ErrWouldBlock` tant que le premier appelant détient le tampon. Une fois l’indice restitué, le prochain appel à `Get` récupère le même tampon, qui contient encore `ping`.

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

Go 1.27 ou une version ultérieure et un système 64 bits sont nécessaires.

```sh
go get code.hybscloud.com/iobuf
```

## Opérations sur le pool

[`NewBoundedPool[T]`](bounded_pool.go) arrondit la capacité demandée à la puissance de deux supérieure ou égale. Les valeurs admises vont de 1 à 2³¹. `Cap()` indique le nombre réel d’emplacements. Appelez `Fill` une seule fois avant la première acquisition. La fonction de création est appelée une fois par emplacement.

Par défaut, `Get` attend qu’un emplacement se libère et `Put` attend de la place dans la file des indices. Pour utiliser le mode non bloquant, appelez `SetNonblock(true)` avant de partager le pool. Dans les deux modes, plusieurs goroutines peuvent appeler `Get` et `Put` simultanément.

| Appel | En cas de succès | `iox.ErrWouldBlock` |
|---|---|---|
| `Get()` | Utilisez l’indice renvoyé pour accéder à l’emplacement. | Aucun emplacement disponible. Ignorez l’indice et réessayez plus tard. |
| `Put(idx)` | Cessez d’utiliser l’emplacement et toute vue sur ses octets. | La file des indices était pleine. Vous détenez toujours l’indice. |

Restituez chaque indice au même pool une seule fois par acquisition. Si la restitution échoue, vérifiez à qui elle incombe avant de réessayer. Le pool ne suit pas les détenteurs des indices et n’efface pas les données. Pour les transferts entre goroutines et les E/S asynchrones, consultez le [guide de restitution d’un tampon](agents/return.md).

## Stockage des tampons

### Slices et tableaux

`Value` renvoie une copie de la valeur stockée. Avec `BoundedPool[[]byte]`, le slice partage les octets de l’emplacement. Dans `Fill`, allouez une zone distincte pour chaque emplacement. Les écritures via le slice modifient les octets stockés. Utilisez `SetValue` pour enregistrer une nouvelle longueur ou remplacer le slice.

Les tampons de taille fixe sont des tableaux. Si vous modifiez une copie locale de `SmallBuffer`, le contenu de l’emplacement reste intact jusqu’à ce que `SetValue` y recopie le tableau.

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

`*BoundedPool[T]` implémente [`Pool[int]`](pool.go). Lorsque `T` est l’un des douze types de tampons de taille fixe, le pool implémente aussi `IndirectPool[T]`.

### Tailles des tampons

Les douze [types de tampons](buffers.go) se suivent par taille croissante, chaque taille valant quatre fois la précédente. Chaque constructeur de pool prend une capacité en argument. Utilisez la fonction de création correspondante, comme dans `pool.Fill(iobuf.NewSmallBuffer)`.

| Type de tableau | Taille | Constructeur du pool |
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

`TierBySize(n)` choisit le plus petit palier pouvant contenir `n` octets. `BufferSizeFor(n)` renvoie sa taille. Les deux fonctions se limitent au palier Titan. Vérifiez donc séparément les demandes de plus de 128 Mio. Le palier détermine la longueur du tableau. L’alignement dépend de l’allocation.

### Copies et vues

`ArrayFromSlice` copie un tableau à partir d’un décalage exprimé en octets. `SliceOfArray` donne accès à la même mémoire sous forme de slice de tableaux. Le décalage doit être positif ou nul et l’espace restant doit suffire à tous les tableaux. La vue doit contenir au moins un tableau.

```go
data := make([]byte, 2*iobuf.BufferSizePico)
first := iobuf.ArrayFromSlice[iobuf.PicoBuffer](data, 0)
blocks := iobuf.SliceOfArray[iobuf.PicoBuffer](data, 0, 2)
blocks[0][0] = 7
fmt.Println(data[0], first[0]) // 7 0
```

## Mémoire alignée

`AlignedMem(size, alignment)` aligne le début d’un slice d’octets. `AlignedMemBlock()` utilise `PageSize` pour la taille et l’alignement. La valeur par défaut est de 4096 octets. Pour la modifier, appelez `SetPageSize` pendant l’initialisation.

`AlignedMemBlocks(n, pageSize)` divise une seule allocation en `n` blocs alignés de `pageSize` octets. Dans cet exemple, deux blocs fournissent les deux zones mémoire d’une opération d’E/S vectorielle.

```go
blocks := iobuf.AlignedMemBlocks(2, 4096)
vec := iobuf.IoVecFromBytesSlice(blocks)
fmt.Println(len(vec), vec[0].Len, vec[1].Len) // 2 4096 4096
```

`CacheLineAlignedMem` et `CacheLineAlignedMemBlocks` utilisent `CacheLineSize`, soit 128 octets sur arm64 et 64 sur les autres architectures prises en charge. Pour allouer chaque slice séparément, utilisez `NewBuffers(n, size)`.

## E/S vectorielles

[`IoVecFrom`](iovec.go) crée un descripteur par tableau sans copier les octets. `IoVecFromBytesSlice` utilise la longueur actuelle de chaque slice. `IoVecFromRegisteredBuffers` décrit des tableaux `RegisterBuffer` de 128 Kio.

```go
buffers := make([]iobuf.SmallBuffer, 2)
vec := iobuf.IoVecFrom(buffers)
addr, n := iobuf.IoVecAddrLen(vec)
fmt.Println(addr != 0, n, vec[0].Len) // true 2 2048

buffers[0][0] = 7
fmt.Println(*vec[0].Base) // 7
```

`IoVecAddrLen` renvoie l’adresse du premier descripteur et le nombre de descripteurs, ou `(0, 0)` si le vecteur est vide. Un `uintptr` seul n’empêche pas le ramasse-miettes de récupérer la mémoire. Gardez le vecteur et ses tampons accessibles à des adresses stables jusqu’à ce que l’opération cesse de les utiliser.

## Garanties de progression de la file

Le pool conserve les indices libres dans une file sans verrou à plusieurs producteurs et consommateurs. Chaque entrée de 64 bits contient un numéro de tour et un indice ou un marqueur de case vide. Une opération de comparaison et d’échange réussie transfère l’indice. Si l’appelant s’interrompt avant d’avancer le curseur, un autre peut le faire à sa place.

Les deux modes utilisent `spin.Wait` pour réessayer les mises à jour en cas de contention. Un appel peut multiplier les tentatives pendant que d’autres progressent. Seul le mode bloquant utilise `iox.Backoff` pour attendre que la file cesse d’être vide ou pleine.

La file utilise des curseurs de 32 bits. Tant qu’une opération s’appuie sur une valeur de curseur enregistrée, moins de 2³¹ transferts peuvent aboutir dans le même sens. Cette limite s’applique à chaque lecture du curseur. Le pool peut effectuer davantage de transferts au cours de sa vie.

[Modèle de la file bornée](spec/BoundedPool.tla) · [Mesures de performances](BENCHMARKS.md) · [Exemples Go](example_test.go)

## Références

- Adam Morrison and Yehuda Afek. [Fast Concurrent Queues for x86 Processors](https://doi.org/10.1145/2442516.2442527). PPoPP 2013.
- Ruslan Nikolaev. [A Scalable, Portable, and Memory-Efficient Lock-Free FIFO Queue](https://arxiv.org/abs/1908.04511). DISC 2019.
- Nikita Koval and Vitaly Aksenov. [Restricted Memory-Friendly Lock-Free Bounded Queues](https://doi.org/10.1145/3332466.3374508). PPoPP 2020.
- Ruslan Nikolaev and Binoy Ravindran. [wCQ: A Fast Wait-Free Queue with Bounded Memory Usage](https://arxiv.org/abs/2201.02179). SPAA 2022.
- Vitaly Aksenov, Nikita Koval, Petr Kuznetsov, and Anton Paramonov. [Memory Bounds for Concurrent Bounded Queues](https://arxiv.org/abs/2104.15003). PPoPP 2024.
- Alexandre Denis and Charles Goedefroit. [NBLFQ: A Lock-Free MPMC Queue Optimized for Low Contention](https://inria.hal.science/hal-04851700/file/article-final.pdf). IPDPS 2025.

## Licence

[MIT](LICENSE)

©2025 [Hayabusa Cloud Co., Ltd.](https://code.hybscloud.com)
