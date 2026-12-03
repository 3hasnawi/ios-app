package main

// #include <stdlib.h>
// typedef void (*transfer_callback)(int, long long, long long);
// static inline void notify_transfer(transfer_callback callback, int stage, long long done, long long total) { callback(stage, done, total); }
import "C"
import (
	"context"
	"payroll/workspace"
	"payroll/workspace/lan"
	"runtime/cgo"
	"unsafe"
)

//export payroll_sync
func payroll_sync(input *C.char, callback C.transfer_callback) *C.char {
	notify := func(active bool) {
		var value C.int
		if active {
			value = 1
		}
		C.notify_transfer(callback, value, 0, 0)
	}
	progress := func(phase int, done, total int64) {
		C.notify_transfer(callback, C.int(phase+1), C.longlong(done), C.longlong(total))
	}
	return C.CString(string(workspace.CallWithProgress([]byte(C.GoString(input)), notify, progress)))
}

type phoneSession struct {
	ctx  context.Context
	stop context.CancelFunc
}

//export payroll_wifi_new
func payroll_wifi_new() C.ulonglong {
	ctx, stop := context.WithCancel(context.Background())
	return C.ulonglong(cgo.NewHandle(phoneSession{ctx, stop}))
}

//export payroll_wifi_cancel
func payroll_wifi_cancel(id C.ulonglong) { cgo.Handle(id).Value().(phoneSession).stop() }

//export payroll_wifi_free
func payroll_wifi_free(id C.ulonglong) { payroll_wifi_cancel(id); cgo.Handle(id).Delete() }

//export payroll_wifi_phone_sends
func payroll_wifi_phone_sends(code *C.char) C.int {
	send, err := lan.PhoneSends(C.GoString(code))
	if err != nil {
		return -1
	}
	if send {
		return 1
	}
	return 0
}

//export payroll_wifi_client
func payroll_wifi_client(id C.ulonglong, code, path *C.char, send C.int, callback C.transfer_callback) *C.char {
	session := cgo.Handle(id).Value().(phoneSession)
	err := lan.Client(session.ctx, C.GoString(code), send != 0, C.GoString(path), func(done, total int64) {
		C.notify_transfer(callback, send, C.longlong(done), C.longlong(total))
	})
	if err != nil {
		return C.CString(err.Error())
	}
	return nil
}

//export payroll_sync_free
func payroll_sync_free(p *C.char) { C.free(unsafe.Pointer(p)) }
func main()                       {}
