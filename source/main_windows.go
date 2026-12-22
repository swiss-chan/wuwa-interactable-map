package main

import (
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	kernel = syscall.NewLazyDLL("kernel32.dll")
	user   = syscall.NewLazyDLL("user32.dll")
	shell  = syscall.NewLazyDLL("shell32.dll")
	kept   []*uint16
)

// The lock belongs to the main thread, so stay on it.
func init() { runtime.LockOSThread() }

func wide(s string) uintptr {
	p, _ := syscall.UTF16PtrFromString(s)
	kept = append(kept, p) // Windows still reads it, so it must stay in memory.
	return uintptr(unsafe.Pointer(p))
}

// Shows a message box, for trouble that happens before the page is open.
func tellUser(s string) { user.NewProc("MessageBoxW").Call(0, wide(s), wide("WuWa Map"), 0x30) }

// Only one copy downloads at a time. The .bat versions use the same name.
func claim(wait bool) bool {
	for i := 0; ; i++ {
		h, _, err := kernel.NewProc("CreateMutexW").Call(0, 1, wide("WuWaMapDownload"))
		if h == 0 {
			return true
		}
		if err != syscall.ERROR_ALREADY_EXISTS {
			return true // Windows gives it back when the program ends.
		}
		kernel.NewProc("CloseHandle").Call(h)
		if !wait || i > 100 {
			return false
		}
		time.Sleep(100 * time.Millisecond)
	}
}

// Starts the new version once this one is about to close.
func restart(me string) error { return exec.Command(me, "--updated").Start() }

func bravePath(root syscall.Handle) string {
	var k syscall.Handle
	p, _ := syscall.UTF16PtrFromString(`Software\Microsoft\Windows\CurrentVersion\App Paths\brave.exe`)
	if syscall.RegOpenKeyEx(root, p, 0, syscall.KEY_READ, &k) != nil {
		return ""
	}
	defer syscall.RegCloseKey(k)
	var kind uint32
	b := make([]uint16, 1024)
	n := uint32(len(b)*2 - 2)
	if syscall.RegQueryValueEx(k, nil, nil, &kind, (*byte)(unsafe.Pointer(&b[0])), &n) != nil || kind != syscall.REG_SZ {
		return ""
	}
	return strings.Trim(syscall.UTF16ToString(b), `"`)
}

// Opens the page in Brave, or in the usual browser.
func openMap() {
	file := filepath.Join(home, "wuwa-map.html")
	link := (&url.URL{Scheme: "file", Path: "/" + filepath.ToSlash(file)}).String()
	tries := []string{bravePath(syscall.HKEY_CURRENT_USER), bravePath(syscall.HKEY_LOCAL_MACHINE)}
	for _, d := range []string{"ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA"} {
		tries = append(tries, filepath.Join(os.Getenv(d), `BraveSoftware\Brave-Browser\Application\brave.exe`))
	}
	before := mapWindows()
	for _, b := range tries {
		if b != "" && exists(b) && exec.Command(b, "--start-maximized", "--app="+link).Start() == nil {
			opening.Add(1)
			go fillScreen(before)
			return
		}
	}
	if r, _, _ := shell.NewProc("ShellExecuteW").Call(0, wide("open"), wide(file), 0, 0, 1); r <= 32 {
		tellUser("WuWa Map could not open your browser. Open this file yourself: " + file)
	}
}

// The windows of Brave that show the map, open or still opening.
func mapWindows() map[uintptr]bool {
	out := map[uintptr]bool{}
	class := wide("Chrome_WidgetWin_1")
	for w := uintptr(0); len(out) < 100; {
		if w, _, _ = user.NewProc("FindWindowExW").Call(0, w, class, 0); w == 0 {
			break
		}
		t := make([]uint16, 200)
		user.NewProc("GetWindowTextW").Call(w, uintptr(unsafe.Pointer(&t[0])), uintptr(len(t)))
		if v, _, _ := user.NewProc("IsWindowVisible").Call(w); v != 0 && strings.Contains(syscall.UTF16ToString(t), "WuWa map") {
			out[w] = true
		}
	}
	return out
}

// Makes the window that just opened as large as its screen. Brave ignores the wish for that when it is already running.
func fillScreen(before map[uintptr]bool) {
	defer opening.Done()
	for i := 0; i < 80; i++ {
		for w := range mapWindows() {
			if !before[w] {
				user.NewProc("ShowWindow").Call(w, 3)
				return
			}
		}
		time.Sleep(100 * time.Millisecond)
	}
	note("The map's window was not found, so its size stays as it is.")
}

// The user's Downloads folder, wherever it is.
func downloads() string {
	id := [16]byte{0x90, 0xe2, 0x4d, 0x37, 0x3f, 0x12, 0x65, 0x45, 0x91, 0x64, 0x39, 0xc4, 0x92, 0x5e, 0x46, 0x7b}
	var p *uint16
	r, _, _ := shell.NewProc("SHGetKnownFolderPath").Call(uintptr(unsafe.Pointer(&id[0])), 0, 0, uintptr(unsafe.Pointer(&p)))
	if r != 0 || p == nil {
		return ""
	}
	defer syscall.NewLazyDLL("ole32.dll").NewProc("CoTaskMemFree").Call(uintptr(unsafe.Pointer(p)))
	return syscall.UTF16ToString(unsafe.Slice(p, 1024)[:])
}
