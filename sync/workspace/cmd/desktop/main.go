package main

import (
	"fmt"
	"io"
	"os"
	"payroll/workspace"
)

func main() {
	if len(os.Args) == 2 && os.Args[1] == "--wifi" {
		if err := wifiSession(); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	data, e := io.ReadAll(io.LimitReader(os.Stdin, 32<<20))
	if e != nil {
		os.Exit(1)
	}
	var onTransfer func(bool)
	var progress func(int, int64, int64)
	if len(os.Args) == 2 && os.Args[1] == "--transfer-events" {
		progress = func(phase int, done, total int64) { fmt.Fprintln(os.Stderr, "progress", phase, done, total) }
		onTransfer = func(active bool) { fmt.Fprintln(os.Stderr, "transfer", active) }
	}
	os.Stdout.Write(workspace.CallWithProgress(data, onTransfer, progress))
}
