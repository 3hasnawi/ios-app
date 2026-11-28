package main

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"os"

	qrcode "github.com/skip2/go-qrcode"
	"payroll/workspace/lan"
)

func wifiSession() error {
	input := bufio.NewReader(os.Stdin)
	line, e := input.ReadBytes('\n')
	if e != nil {
		return e
	}
	var r struct {
		IP, Path string
		Send     bool
	}
	if e = json.Unmarshal(line, &r); e != nil {
		return e
	}
	ctx, stop := context.WithCancel(context.Background())
	defer stop()
	// إغلاق البرنامج الأب يغلق الأنبوب وينهي انتظار الجلسة.
	go func() { io.Copy(io.Discard, input); stop() }()
	events := json.NewEncoder(os.Stdout)
	return lan.Serve(ctx, r.IP, r.Send, r.Path, func(code string) error {
		png, e := qrcode.Encode(code, qrcode.Medium, 320)
		if e != nil {
			return e
		}
		return events.Encode(map[string]any{"qr": png})
	}, func(done, total int64) { _ = events.Encode(map[string]int64{"done": done, "total": total}) })
}
