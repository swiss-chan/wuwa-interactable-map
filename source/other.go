//go:build !windows

package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"time"
)

// This file is only for testing on a computer without Windows.

func tellUser(s string) { fmt.Println("MESSAGE", s) }

var lock *os.File

func claim(wait bool) bool {
	lock, _ = os.Create(filepath.Join(home, "lock"))
	for i := 0; ; i++ {
		if syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) == nil {
			return true
		}
		if !wait || i > 100 {
			return false
		}
		time.Sleep(100 * time.Millisecond)
	}
}
func restart(me string) error {
	c := exec.Command(me, "--updated")
	c.Stdout = os.Stdout
	return c.Start()
}
func openMap() { fmt.Println("OPEN", filepath.Join(home, "wuwa-map.html")) }

func downloads() string { return os.Getenv("WUWA_TEST_DOWNLOADS") }
