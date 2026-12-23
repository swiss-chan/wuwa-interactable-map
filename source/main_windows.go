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

// Whether the map has a window without tabs.
var ownWindow bool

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
var lock uintptr

func claim(wait bool) bool {
	for i := 0; ; i++ {
		h, _, err := kernel.NewProc("CreateMutexW").Call(0, 1, wide("WuWaMapDownload"))
		if h == 0 {
			return true
		}
		if err != syscall.ERROR_ALREADY_EXISTS {
			lock = h
			return true
		}
		kernel.NewProc("CloseHandle").Call(h)
		if !wait || i > 100 {
			return false
		}
		time.Sleep(100 * time.Millisecond)
	}
}

// Lets the next copy download, while this one stays for the miniplayer.
func release() {
	if lock != 0 {
		kernel.NewProc("CloseHandle").Call(lock)
		lock = 0
	}
}

// Starts the new version once this one is about to close.
func restart(me string) error { return exec.Command(me, "--updated").Start() }

// Reads the text of a registry key. An empty name reads its default value.
func regText(root syscall.Handle, path string) string {
	var k syscall.Handle
	p, _ := syscall.UTF16PtrFromString(path)
	if syscall.RegOpenKeyEx(root, p, 0, syscall.KEY_READ, &k) != nil {
		return ""
	}
	defer syscall.RegCloseKey(k)
	var kind uint32
	b := make([]uint16, 1024)
	n := uint32(len(b)*2 - 2)
	if syscall.RegQueryValueEx(k, nil, nil, &kind, (*byte)(unsafe.Pointer(&b[0])), &n) != nil || kind != syscall.REG_SZ && kind != syscall.REG_EXPAND_SZ {
		return ""
	}
	return syscall.UTF16ToString(b)
}

// The program in a command such as "C:\\...\\firefox.exe" -osint -url "%1".
func exeOf(command string) string {
	command = strings.TrimSpace(command)
	if strings.HasPrefix(command, `"`) {
		command, _, _ = strings.Cut(command[1:], `"`)
	} else if i := strings.Index(strings.ToLower(command), ".exe"); i > 0 {
		command = command[:i+4]
	}
	if command == "" || !exists(command) {
		return ""
	}
	return command
}

// Every browser that told Windows it is one.
func findBrowsers() (out []browser) {
	seen := map[string]bool{}
	add := func(name, exe string) {
		if k := strings.ToLower(exe); exe != "" && !seen[k] && !strings.HasSuffix(k, "iexplore.exe") {
			seen[k] = true
			out = append(out, browser{name, exe})
		}
	}
	for _, root := range []syscall.Handle{syscall.HKEY_CURRENT_USER, syscall.HKEY_LOCAL_MACHINE} {
		const list = `Software\Clients\StartMenuInternet`
		var k syscall.Handle
		p, _ := syscall.UTF16PtrFromString(list)
		if syscall.RegOpenKeyEx(root, p, 0, syscall.KEY_READ, &k) != nil {
			continue
		}
		for i := uint32(0); i < 100; i++ {
			b := make([]uint16, 256)
			n := uint32(len(b))
			if syscall.RegEnumKeyEx(k, i, &b[0], &n, nil, nil, nil, nil) != nil {
				break
			}
			id := syscall.UTF16ToString(b)
			name := strings.TrimSpace(regText(root, list+`\`+id))
			if name == "" || strings.HasPrefix(name, "@") {
				name = id
			}
			add(name, exeOf(regText(root, list+`\`+id+`\shell\open\command`)))
		}
		syscall.RegCloseKey(k)
		add("Brave", exeOf(regText(root, `Software\Microsoft\Windows\CurrentVersion\App Paths\brave.exe`)))
	}
	for _, d := range []string{"ProgramFiles", "ProgramFiles(x86)", "LOCALAPPDATA"} {
		add("Brave", exeOf(filepath.Join(os.Getenv(d), `BraveSoftware\Brave-Browser\Application\brave.exe`)))
	}
	return
}

// The browser that Windows opens web links with.
func usualBrowser() string {
	b := make([]uint16, 1024)
	n := uint32(len(b))
	r, _, _ := syscall.NewLazyDLL("shlwapi.dll").NewProc("AssocQueryStringW").Call(0, 2, wide("https"), wide("open"), uintptr(unsafe.Pointer(&b[0])), uintptr(unsafe.Pointer(&n)))
	if r != 0 {
		return ""
	}
	exe := syscall.UTF16ToString(b)
	if !exists(exe) || strings.EqualFold(filepath.Base(exe), "OpenWith.exe") || strings.EqualFold(filepath.Base(exe), "LaunchWinApp.exe") {
		return ""
	}
	return exe
}

// Opens the page in the chosen browser, or the usual one, in a window of its own where the browser can do that.
func openMap() {
	file := filepath.Join(home, "wuwa-map.html")
	link := (&url.URL{Scheme: "file", Path: "/" + filepath.ToSlash(file)}).String()
	browsers = findBrowsers()
	before := mapWindows()
	for _, b := range pickBrowser(usualBrowser(), usedBefore) {
		args, own := openWith(b.Exe, link)
		if exec.Command(b.Exe, args...).Start() == nil {
			using, ownWindow = b.Name, len(args) == 2 && strings.HasPrefix(args[1], "--app=")
			note("Opened in %s.", b.Name)
			if own {
				opening.Add(1)
				go fillScreen(before)
			}
			return
		}
	}
	if r, _, _ := shell.NewProc("ShellExecuteW").Call(0, wide("open"), wide(file), 0, 0, 1); r <= 32 {
		tellUser("WuWa Map could not open your browser. Open this file yourself: " + file)
	}
}

// After an update the map is open already. This only finds out in which browser, by choosing the same way.
func knowMap() {
	browsers = findBrowsers()
	if order := pickBrowser(usualBrowser(), usedBefore); len(order) > 0 {
		args, _ := openWith(order[0].Exe, "x")
		using, ownWindow = order[0].Name, len(args) == 2 && strings.HasPrefix(args[1], "--app=")
	}
}

// The browser windows that show the map, open or still opening.
func mapWindows() map[uintptr]bool {
	out := map[uintptr]bool{}
	for w := range titled(mapTitle) {
		out[w] = true
	}
	return out
}

// Makes the window that just opened as large as its screen. A browser that is already running ignores the wish for that.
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
