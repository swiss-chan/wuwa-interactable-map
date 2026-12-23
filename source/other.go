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
func knowMap() {
	browsers = []browser{{"Brave", "/x/brave.exe"}, {"Mozilla Firefox", "/x/firefox.exe"}}
	using = pickBrowser("/x/firefox.exe", usedBefore)[0].Name
}
func openMap() {
	browsers = []browser{{"Brave", "/x/brave.exe"}, {"Mozilla Firefox", "/x/firefox.exe"}}
	b := pickBrowser("/x/firefox.exe", usedBefore)[0]
	using = b.Name
	fmt.Println("OPEN", b.Name, filepath.Join(home, "wuwa-map.html"))
}

func downloads() string { return os.Getenv("WUWA_TEST_DOWNLOADS") }

func release() { syscall.Flock(int(lock.Fd()), syscall.LOCK_UN) }

// Without Windows there is no miniplayer window to look after, so this only waits for the page.
func help() bool {
	if s, _ := time.ParseDuration(os.Getenv("WUWA_TEST_STAY")); s > 0 {
		time.Sleep(s)
		return false
	}
	time.Sleep(3 * time.Second)
	select {
	case <-gotOne:
		time.Sleep(time.Second)
	case <-time.After(40 * time.Second):
	}
	return false
}
