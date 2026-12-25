//go:build darwin && !ios && cgo

package photokit

/*
#cgo LDFLAGS: -framework ImageIO
#include <stdint.h>
#include <stdlib.h>

int  pkAppRunning(void);
void pkAcceptDrops(uintptr_t h, uintptr_t drop, void *window, const char *dir, int compatible);
*/
import "C"

import (
	"errors"
	"os"
	"path/filepath"
	"runtime/cgo"
	"unsafe"
)

// pkDropped is called from Objective-C once per drop, on any thread. The
// handle stays valid for as long as the window accepts drops.
//
//export pkDropped
func pkDropped(h C.uintptr_t, data *C.char, msg *C.char, x, y C.int) {
	fn := cgo.Handle(h).Value().(func(Drop))
	d := Drop{Photos: parsePhotos(C.GoString(data)), X: int(x), Y: int(y)}
	if m := C.GoString(msg); m != "" {
		d.Err = errors.New("photokit: " + m)
	}
	go fn(d)
}

func acceptDrops(o DropOptions, fn func(Drop)) error {
	if fn == nil {
		return errors.New("photokit: AcceptPromisedDrops needs a function")
	}
	if C.pkAppRunning() == 0 {
		return ErrNoApp
	}
	dir := o.Dir
	if dir == "" {
		dir = os.TempDir()
	}
	dir, err := filepath.Abs(dir)
	if err != nil {
		return err
	}
	cdir := C.CString(dir)
	defer C.free(unsafe.Pointer(cdir))
	compat := C.int(0)
	if o.Compatible {
		compat = 1
	}
	drop := cgo.NewHandle(fn)
	r := call(func(h C.uintptr_t) {
		C.pkAcceptDrops(h, C.uintptr_t(drop), o.Window, cdir, compat)
	})
	if err := r.err(); err != nil {
		drop.Delete()
		return err
	}
	return nil
}
