// ©Hayabusa Cloud Co., Ltd. 2026. All rights reserved.
// Use of this source code is governed by a MIT-style
// license that can be found in the LICENSE file.

package iobuf_test

import (
	"fmt"

	"code.hybscloud.com/iobuf"
	"code.hybscloud.com/iox"
)

// A single slot stays in use until its owner returns the index.
func ExampleBoundedPool_Get() {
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
	fmt.Println(iox.IsWouldBlock(err))
	if err := pool.Put(idx); err != nil {
		panic(err)
	}

	next, err := pool.Get()
	if err != nil {
		panic(err)
	}
	fmt.Println(next == idx, string(pool.Value(next)[:4]))
	fmt.Println(pool.Put(next))

	// Output:
	// true
	// true ping
	// <nil>
}

// A SmallBuffer is an array. Store the modified copy to update the slot.
func ExampleBoundedPool_SetValue() {
	pool := iobuf.NewSmallBufferPool(1)
	pool.Fill(iobuf.NewSmallBuffer)
	idx, err := pool.Get()
	if err != nil {
		panic(err)
	}

	buf := pool.Value(idx)
	buf[0] = 7
	fmt.Println(pool.Value(idx)[0])
	pool.SetValue(idx, buf)
	fmt.Println(pool.Value(idx)[0])
	fmt.Println(pool.Put(idx))

	// Output:
	// 0
	// 7
	// <nil>
}

// A typed view and a copied array respond differently to the same write.
func ExampleSliceOfArray() {
	data := make([]byte, 2*iobuf.BufferSizePico)
	first := iobuf.ArrayFromSlice[iobuf.PicoBuffer](data, 0)
	blocks := iobuf.SliceOfArray[iobuf.PicoBuffer](data, 0, 2)
	blocks[0][0] = 7
	fmt.Println(data[0], first[0])

	// Output:
	// 7 0
}

// Each descriptor points to the bytes of an original buffer.
func ExampleIoVecFrom() {
	buffers := make([]iobuf.SmallBuffer, 2)
	vec := iobuf.IoVecFrom(buffers)
	addr, n := iobuf.IoVecAddrLen(vec)
	fmt.Println(addr != 0, n, vec[0].Len)

	buffers[0][0] = 7
	fmt.Println(*vec[0].Base)

	// Output:
	// true 2 2048
	// 7
}

// Two page-sized blocks can supply two descriptors for a single operation.
func ExampleAlignedMemBlocks() {
	blocks := iobuf.AlignedMemBlocks(2, 4096)
	vec := iobuf.IoVecFromBytesSlice(blocks)
	fmt.Println(len(vec), vec[0].Len, vec[1].Len)

	// Output:
	// 2 4096 4096
}
