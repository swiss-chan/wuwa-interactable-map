package main

import (
	"fmt"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

// While the map is open, the program stays to open the miniplayer in a window of its own and to keep that on top.
// The page asks for it with its title, because every browser lets it change that. It only looks at the titles of windows.

const (
	mapTitle  = "WuWa map"
	miniTitle = "WuWa miniplayer"
	wish      = "\u2022 miniplayer" // In the title of the map while it waits for the miniplayer.
)

type box struct{ L, T, R, B int32 }

func titled(start string) map[uintptr]string {
	out := map[uintptr]string{}
	t := make([]uint16, 200)
	for w := uintptr(0); len(out) < 100; {
		if w, _, _ = user.NewProc("FindWindowExW").Call(0, w, 0, 0); w == 0 {
			break
		}
		t[0] = 0
		if n, _, _ := user.NewProc("GetWindowTextW").Call(w, uintptr(unsafe.Pointer(&t[0])), uintptr(len(t))); n == 0 {
			continue
		}
		s := syscall.UTF16ToString(t)
		if !strings.HasPrefix(s, start) {
			continue
		}
		if v, _, _ := user.NewProc("IsWindowVisible").Call(w); v != 0 {
			out[w] = s
		}
	}
	return out
}

// Asks the browser that shows the map for a window without tabs and address bar. Not every browser has that.
func openMini() bool {
	link := (&url.URL{Scheme: "file", Path: "/" + filepath.ToSlash(filepath.Join(home, "wuwa-map.html"))}).String() + "#mini"
	for _, b := range browsers {
		if b.Name != using {
			continue
		}
		if args, _ := openWith(b.Exe, link); len(args) == 2 && strings.HasPrefix(args[1], "--app=") {
			return exec.Command(b.Exe, "--window-size=380,430", args[1]).Start() == nil
		}
	}
	return false
}

func miniFile() string { return filepath.Join(home, "miniplayer.txt") }

// Where the miniplayer was last time, or the lower right corner.
func miniPlace() box {
	var r box
	if b, err := os.ReadFile(miniFile()); err == nil {
		if n, _ := fmt.Sscan(string(b), &r.L, &r.T, &r.R, &r.B); n == 4 && r.R-r.L >= 150 && r.B-r.T >= 150 {
			if m, _, _ := user.NewProc("MonitorFromRect").Call(uintptr(unsafe.Pointer(&r)), 0); m != 0 { // Still on a screen.
				return r
			}
		}
	}
	var a box
	user.NewProc("SystemParametersInfoW").Call(0x30, 0, uintptr(unsafe.Pointer(&a)), 0) // The screen without the taskbar.
	if a.R-a.L < 500 || a.B-a.T < 500 {
		return box{60, 60, 440, 490}
	}
	return box{a.R - 400, a.B - 450, a.R - 20, a.B - 20}
}

func onTop(w uintptr, r *box) {
	const quiet, stay = 0x10, 0x3 // Do not take the keyboard. Keep place and size.
	if r != nil {
		user.NewProc("SetWindowPos").Call(w, ^uintptr(0), uintptr(r.L), uintptr(r.T), uintptr(r.R-r.L), uintptr(r.B-r.T), quiet)
		return
	}
	user.NewProc("SetWindowPos").Call(w, ^uintptr(0), 0, 0, 0, 0, quiet|stay)
}

// Runs until the map is closed, or a newer copy of the program takes over.
func help() (replaced bool) {
	me := fmt.Sprint(os.Getpid(), "-", time.Now().UnixNano())
	flag := filepath.Join(home, "helper.txt")
	put(flag, []byte(me))
	asked, launched, seen, last := false, time.Time{}, false, time.Now()
	placed, was, saved := map[uintptr]bool{}, box{}, box{}
	keepPlace := func() {
		if was != saved && was != (box{}) {
			put(miniFile(), []byte(fmt.Sprint(was.L, " ", was.T, " ", was.R, " ", was.B)))
			saved = was
		}
	}
	defer keepPlace()
	for n := 1; ; n++ {
		time.Sleep(250 * time.Millisecond)
		if n%8 == 0 {
			if b, err := os.ReadFile(flag); err == nil && string(b) != me {
				return true
			}
			keepPlace()
		}
		maps, minis, want := titled(mapTitle), titled(miniTitle), false
		for _, t := range maps {
			want = want || strings.Contains(t, wish)
		}
		if want && !asked && len(minis) == 0 && openMini() {
			launched = time.Now()
		}
		asked = want
		for w, t := range minis {
			if strings.Contains(t, "(closed)") { // The page is done, but its browser did not let it close itself.
				user.NewProc("PostMessageW").Call(w, 0x10, 0, 0)
				continue
			}
			if !placed[w] {
				placed[w] = true
				if time.Since(launched) < 20*time.Second {
					r := miniPlace()
					user.NewProc("ShowWindow").Call(w, 4) // As a normal window, in case the browser opened it full size.
					onTop(w, &r)
				} else {
					onTop(w, nil)
				}
				continue
			}
			if s, _, _ := user.NewProc("GetWindowLongW").Call(w, ^uintptr(19)); s&8 == 0 { // -20, the extended style.
				onTop(w, nil)
			}
			small, _, _ := user.NewProc("IsIconic").Call(w)
			large, _, _ := user.NewProc("IsZoomed").Call(w)
			var r box
			if ok, _, _ := user.NewProc("GetWindowRect").Call(w, uintptr(unsafe.Pointer(&r))); ok != 0 && small == 0 && large == 0 {
				was = r
			}
		}
		if len(maps) > 0 {
			seen, last = true, time.Now()
			continue
		}
		wait := 90 * time.Second // The browser may still be starting.
		if seen {
			wait = 6 * time.Second
			if !ownWindow { // A map in a tab is out of sight while another tab is open.
				wait = 10 * time.Minute
			}
		}
		if time.Since(last) > wait {
			for w := range minis {
				user.NewProc("PostMessageW").Call(w, 0x10, 0, 0)
			}
			return false
		}
	}
}
