// main.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: SDCore's C interface (Docs/design/01-DESIGN.md §4.2), built with -buildmode=c-archive
// into SDCore.xcframework and linked into the app: three functions, messages both ways.
//
//   sdcore_start(callback, context)  starts the core; every CoreToApp message is handed to
//                                    callback(context, bytes, length)
//   sdcore_send(bytes, length)       one AppToCore message; the bytes are copied before it returns
//   sdcore_stop()                    leaves every program to its keeper and stops the core; once it
//                                    returns, the callback is never called again
//
// Notes:
// - The callback runs on the core's goroutines, one call at a time, and must not block: it copies
//   the bytes, which are only valid during the call, and hands them on.
// - cgo cannot call a C function pointer directly; sdcore_call does it from C.
// - A second sdcore_start without sdcore_stop in between is ignored.

package main

/*
#include <stdint.h>
#include <stddef.h>

typedef void (*sdcore_callback)(void *context, const uint8_t *bytes, size_t length);

static inline void sdcore_call(sdcore_callback callback, void *context, const uint8_t *bytes, size_t length) {
	callback(context, bytes, length);
}
*/
import "C"

import (
	"sync"
	"unsafe"

	"github.com/kennss/spectashell/core/internal/bus"
)

var (
	mu   sync.Mutex
	core *bus.Core
)

//export sdcore_start
func sdcore_start(callback C.sdcore_callback, context unsafe.Pointer) {
	mu.Lock()
	defer mu.Unlock()
	if core != nil {
		return
	}
	core = bus.New(func(b []byte) {
		if len(b) == 0 {
			C.sdcore_call(callback, context, nil, 0)
			return
		}
		C.sdcore_call(callback, context, (*C.uint8_t)(unsafe.Pointer(&b[0])), C.size_t(len(b)))
	})
}

//export sdcore_send
func sdcore_send(bytes *C.uint8_t, length C.size_t) {
	mu.Lock()
	c := core
	mu.Unlock()
	if c == nil || length == 0 {
		return
	}
	// Send copies the bytes before it returns.
	c.Send(unsafe.Slice((*byte)(unsafe.Pointer(bytes)), int(length)))
}

//export sdcore_stop
func sdcore_stop() {
	mu.Lock()
	c := core
	core = nil
	mu.Unlock()
	if c != nil {
		c.Stop()
	}
}

func main() {}
