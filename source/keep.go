package main

import (
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

// Backups of the player's progress. The browser keeps the progress, so clearing its data would lose it.
// The page hands a copy over each time the map opens. They are kept in %LOCALAPPDATA%\WuWa Map\backups.

type doorNote struct {
	Port int    `json:"port"`
	Key  string `json:"key"`
}

var (
	door   *doorNote // Where the page can bring its progress, while the program runs.
	keeps  string    // Changes when backup.js does.
	gotOne = make(chan bool, 1)
)

type progress struct {
	Wuwa int               `json:"wuwa"`
	Got  []string          `json:"got"`
	Pins []json.RawMessage `json:"pins"`
}

type backup struct {
	name string
	body []byte
	at   time.Time
	progress
}

const stampForm = "2006-01-02-150405"

func readBackup(b []byte) (p progress, ok bool) {
	return p, json.Unmarshal(b, &p) == nil && p.Wuwa == 1 && p.Got != nil && p.Pins != nil
}

func backupDir() string { return filepath.Join(home, "backups") }

// All backups, newest first.
func backups() (out []backup) {
	l, _ := os.ReadDir(backupDir())
	for _, f := range l {
		at, err := time.ParseInLocation(stampForm, strings.TrimSuffix(strings.TrimPrefix(f.Name(), "progress-"), ".json"), time.Local)
		if err != nil {
			continue
		}
		b, _ := os.ReadFile(filepath.Join(backupDir(), f.Name()))
		if p, ok := readBackup(b); ok {
			out = append(out, backup{f.Name(), b, at, p})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].at.After(out[j].at) })
	return
}

// The part that matters: the time of the backup and the view do not make it a new one.
func heart(b []byte) string {
	m := map[string]json.RawMessage{}
	json.Unmarshal(b, &m)
	return string(m["got"]) + string(m["pins"]) + string(m["skips"]) + string(m["sets"])
}

// Keeps one backup. The 30 newest stay, and always the one with the most collected.
func keep(b []byte, at time.Time) bool {
	p, ok := readBackup(b)
	if !ok || !json.Valid(b) {
		return false
	}
	old := backups()
	for _, o := range old {
		if heart(o.body) == heart(b) {
			return true
		}
	}
	os.MkdirAll(backupDir(), 0o755)
	name := "progress-" + at.Format(stampForm) + ".json"
	if err := put(filepath.Join(backupDir(), name), b); err != nil {
		note("The backup could not be saved: %v", err)
		return false
	}
	note("Backed up %d collected and %d pins.", len(p.Got), len(p.Pins))
	old = backups()
	most := fullest(old)
	for i, o := range old {
		if i >= 30 && i != most {
			os.Remove(filepath.Join(backupDir(), o.name))
		}
	}
	return true
}

func fullest(l []backup) (n int) {
	for i := range l {
		if len(l[i].Got) > len(l[n].Got) {
			n = i
		}
	}
	return
}

// The page also sends its progress right after every change. That goes to one file that is always written over.
func latestFile() string { return filepath.Join(backupDir(), "latest.json") }

func keepLatest(b []byte) bool {
	if _, ok := readBackup(b); !ok {
		return false
	}
	latestTurn.Lock()
	defer latestTurn.Unlock()
	os.MkdirAll(backupDir(), 0o755)
	return put(latestFile(), b) == nil
}

var latestTurn sync.Mutex

func latest() (backup, bool) {
	s, err := os.Stat(latestFile())
	if err != nil {
		return backup{}, false
	}
	b, _ := os.ReadFile(latestFile())
	p, ok := readBackup(b)
	return backup{"latest.json", b, s.ModTime(), p}, ok
}

// Markers that an older backup has as collected and the newest one does not, with the time of the last backup that had them.
func missing(l []backup) [][2]any {
	out, seen := [][2]any{}, map[string]bool{}
	for i, o := range l {
		for _, id := range o.Got {
			if !seen[id] && i > 0 {
				out = append(out, [2]any{id, o.at.UnixMilli()})
			}
			seen[id] = true
		}
	}
	return out
}

// Tells the page about the newest backup, and about the fullest one when that is older.
func showBackups() {
	type row struct {
		At   int64           `json:"at"`
		Got  int             `json:"got"`
		Pins int             `json:"pins"`
		Data json.RawMessage `json:"data"`
	}
	l, out := backups(), []row{}
	if n, ok := latest(); ok && (len(l) == 0 || n.at.After(l[0].at) && heart(n.body) != heart(l[0].body)) {
		l = append([]backup{n}, l...)
	}
	if len(l) > 0 {
		out = append(out, row{l[0].at.UnixMilli(), len(l[0].Got), len(l[0].Pins), l[0].body})
		if m := fullest(l); m > 0 {
			out = append(out, row{l[m].at.UnixMilli(), len(l[m].Got), len(l[m].Pins), l[m].body})
		}
	}
	b, err := json.Marshal(out)
	if err != nil {
		return
	}
	gone, _ := json.Marshal(missing(l))
	put(filepath.Join(data, "backup.js"), []byte("WUWA_BACKUP("+string(b)+","+string(gone)+");"))
	keeps = time.Now().Format("150405.000")
}

// Files away the backups that the page had to download, because the browser did not let it reach the program.
func collectDownloads() {
	dir := downloads()
	if dir == "" {
		return
	}
	l, _ := filepath.Glob(filepath.Join(dir, "wuwa-progress-auto*.json"))
	for _, f := range l {
		s, err := os.Stat(f)
		if err != nil || s.Size() > 20<<20 {
			continue
		}
		if b, err := os.ReadFile(f); err == nil && keep(b, s.ModTime()) {
			os.Remove(f)
		}
	}
}

// Listens on this computer only, for a page that knows the key. Closes when the program ends.
func openDoor() {
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		note("No automatic backup this time: %v", err)
		return
	}
	k := make([]byte, 16)
	if _, err = rand.Read(k); err != nil {
		l.Close()
		return
	}
	door = &doorNote{l.Addr().(*net.TCPAddr).Port, hex.EncodeToString(k)}
	key, host := door.Key, l.Addr().String()
	s := &http.Server{ReadTimeout: 15 * time.Second, WriteTimeout: 90 * time.Second, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != host || !strings.HasPrefix(r.URL.Path, "/"+key) {
			http.Error(w, "", http.StatusNotFound)
			return
		}
		h := w.Header()
		h.Set("Access-Control-Allow-Origin", "*")
		h.Set("Access-Control-Allow-Private-Network", "true")
		if r.Method != http.MethodPost {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		b, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 20<<20))
		if err == nil && r.URL.Path == "/"+key+"/browser" {
			opening.Add(1) // The program stays until this is done.
			defer opening.Done()
			if !changeBrowser(b) {
				http.Error(w, "", http.StatusBadRequest)
				return
			}
			io.WriteString(w, "ok")
			openMap()
			return
		}
		if err == nil && r.URL.Path == "/"+key+"/photo" {
			n, err := photos(string(bytes.TrimSpace(b)))
			if err != nil {
				http.Error(w, "", http.StatusBadGateway)
				return
			}
			fmt.Fprint(w, n)
			return
		}
		if err == nil && r.URL.Path == "/"+key+"/latest" {
			if !keepLatest(bytes.TrimSpace(b)) {
				http.Error(w, "", http.StatusBadRequest)
				return
			}
			io.WriteString(w, "ok")
			return
		}
		if err != nil || r.URL.Path != "/"+key || !keep(bytes.TrimSpace(b), time.Now()) {
			http.Error(w, "", http.StatusBadRequest)
			return
		}
		io.WriteString(w, "ok")
		showBackups()
		tellAgain()
		select {
		case gotOne <- true:
		default:
		}
	})}
	go s.Serve(l)
}
