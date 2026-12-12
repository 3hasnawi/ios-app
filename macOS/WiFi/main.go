package main

/*
#include <stdint.h>
#include <stdlib.h>
typedef int (*Notify)(void *,const char *,int64_t,int64_t);
static inline int tell(Notify cb, void *obj, const char *qr, int64_t done, int64_t total) {
    return cb(obj,qr,done,total);
}
*/
import "C"
import (
	"context"
	"payroll/workspace/lan"
	"time"
	"unsafe"
)

//export macWifiRole
func macWifiRole(code *C.char) C.int {
	send, err := lan.PhoneSends(C.GoString(code))
	if err != nil {
		return -1
	}
	if send {
		return 1
	}
	return 0
}

//export macWifiRun
func macWifiRun(obj unsafe.Pointer, cb C.Notify, host C.int, address *C.char, send C.int, path *C.char) C.int {
	ctx, cancel := context.WithCancel(context.Background())
	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
		ticker := time.NewTicker(80 * time.Millisecond)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				if C.tell(cb, obj, nil, 0, 0) != 0 {
					cancel()
					return
				}
			}
		}
	}()
	defer func() { cancel(); <-stopped }()
	progress := func(done, total int64) {
		if C.tell(cb, obj, nil, C.int64_t(done), C.int64_t(total)) != 0 {
			cancel()
		}
	}
	var err error
	if host != 0 {
		err = lan.Serve(ctx, C.GoString(address), send != 0, C.GoString(path), func(code string) error {
			c := C.CString(code)
			defer C.free(unsafe.Pointer(c))
			if C.tell(cb, obj, c, 0, 0) != 0 {
				cancel()
			}
			return ctx.Err()
		}, progress)
	} else {
		err = lan.Client(ctx, C.GoString(address), send != 0, C.GoString(path), progress)
	}
	if err == nil {
		return 0
	}
	switch err.Error() {
	case "expired":
		return 2
	case "qr", "direction", "identity", "pairing":
		return 3
	case "checksum", "size":
		return 4
	case "connect":
		return 5
	}
	return 1
}
func main() {}
