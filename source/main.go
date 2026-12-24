// WuWa Map. Opens the map, then downloads and refreshes the maps from wuthering.gg and the official map.
// It keeps everything in one folder, %LOCALAPPDATA%\WuWa Map, and never touches the game.
package main

import (
	"bytes"
	"crypto/md5"
	"crypto/sha256"
	_ "embed"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// The version. Raise it here and in page.html (const APP) for every release.
const app = 32

//go:embed page.html
var page string

var (
	base       = "https://wuthering.gg"
	kuroStatic = "https://web-static.kurobbs.com"
	kuroAPI    = "https://api.kurobbs.com"
	siteAPI    = "https://api-wiki-game.ghzs.com/v1d0/web/kurogame-mc/map"
	siteFiles  = "https://static.ghzs666.com/game-wiki/images/"
	updates    = "https://raw.githubusercontent.com/swiss-chan/wuwa-interactable-map/HEAD/"
	home, data string
	logFile    *os.File
	client     = &http.Client{Timeout: 30 * time.Second, Transport: &http.Transport{Proxy: http.ProxyFromEnvironment, DisableCompression: true, MaxIdleConnsPerHost: 8, ForceAttemptHTTP2: true, TLSHandshakeTimeout: 15 * time.Second}}
	stamp      string
	lastTell   time.Time
	rows       []*region
	failed     string
	bs         = bytes.TrimSpace
	opening    sync.WaitGroup // Busy while the map's window is opening.
)

func note(f string, a ...any) {
	if logFile != nil {
		fmt.Fprintf(logFile, time.Now().Format("15:04:05 ")+f+"\r\n", a...)
	}
}

// Whether the map was opened on this computer before this version kept track of the browser.
var usedBefore bool

func main() {
	where := os.Getenv("LOCALAPPDATA")
	if where == "" {
		where, _ = os.UserCacheDir()
	}
	home = filepath.Join(where, "WuWa Map")
	data = filepath.Join(home, "data")
	if err := os.MkdirAll(data, 0o755); err != nil {
		tellUser("WuWa Map could not make its folder: " + err.Error())
		return
	}
	updated := len(os.Args) > 1 && os.Args[1] == "--updated"
	mine := claim(updated)
	if !mine {
		usedBefore = true // Another copy is downloading already. Just show the map.
		openMap()
		opening.Wait()
		return
	}
	defer opening.Wait()
	logFile, _ = os.OpenFile(filepath.Join(home, "log.txt"), os.O_CREATE|os.O_TRUNC|os.O_WRONLY|os.O_APPEND, 0o644)
	note("WuWa Map version %d", app)
	defer func() {
		if x := recover(); x != nil {
			note("Crashed: %v", x)
			tell("", 0, false, "Something went wrong while downloading. Open WuWa Map again to continue.", true)
		}
	}()
	me, _ := os.Executable()
	go func() { // The replaced copy may still be closing.
		for i := 0; i < 20 && os.Remove(me+".old") != nil && exists(me+".old"); i++ {
			time.Sleep(500 * time.Millisecond)
		}
	}()
	file := filepath.Join(home, "wuwa-map.html")
	usedBefore = exists(file)
	if old, _ := os.ReadFile(file); string(old) != page {
		if err := put(file, []byte(page)); err != nil {
			tellUser("WuWa Map could not save its page: " + err.Error())
			return
		}
	}
	myIcons()
	collectDownloads()
	showBackups()
	knownFloors()
	known()
	official := []*region{}
	for _, id := range officialDirs() {
		official = append(official, &region{ID: id})
	}
	own := rows
	rows = append(append([]*region{}, own...), official...)
	saveList()
	if updated {
		knowMap()
	}
	tell("Checking for new maps", 0, true, "", true)
	rows = own
	if !updated {
		openMap()
		tell("Checking for new maps", 0, true, "", true)
		if update(me) {
			return
		}
	}
	openDoor()
	helping = true
	left := make(chan bool, 1)
	go func() { left <- help() }()
	bad, pct := "", 100
	if err := download(); err != nil {
		note("Stopped: %v", err)
		bad, pct = err.Error(), 0
	} else {
		bad = strings.TrimSpace(failed)
		note("Everything is up to date.%s", failed)
	}
	tell("", pct, false, bad, true)
	release()
	if <-left {
		return // A newer copy has taken over.
	}
	door, helping = nil, false
	showBackups()
	tell("", pct, false, bad, true)
}

// Tells the page which pictures are in the my-icons folder. They replace the icons of the marker types they are named after.
func myIcons() {
	dir := filepath.Join(home, "my-icons")
	os.MkdirAll(dir, 0o755)
	l, _ := os.ReadDir(dir)
	names := []string{}
	for _, f := range l {
		switch strings.ToLower(filepath.Ext(f.Name())) {
		case ".png", ".jpg", ".jpeg", ".webp":
			names = append(names, f.Name())
		}
	}
	b, _ := json.Marshal(names)
	put(filepath.Join(data, "my-icons.js"), []byte("WUWA_MINE("+string(b)+");"))
}

/* ---------- New versions ---------- */

// Looks at version.txt on GitHub ("10 <sha256 of WuWa Map.exe>"). A higher version takes this file's place and carries on.
func update(me string) bool {
	quick := *client
	quick.Timeout = 8 * time.Second
	b, code, err := fetch(&quick, updates+"version.txt")
	f := strings.Fields(string(b))
	if err != nil || code != 200 || len(f) != 2 {
		note("Could not check GitHub for a new version (%d %v).", code, err)
		return false
	}
	if v, _ := strconv.Atoi(f[0]); v <= app {
		return false
	}
	tell("Getting the new version of WuWa Map", 0, true, "", true)
	slow := *client
	slow.Timeout = 3 * time.Minute
	b, code, err = fetch(&slow, updates+"WuWa%20Map.exe")
	sum := sha256.Sum256(b)
	if err != nil || code != 200 || !strings.EqualFold(hex.EncodeToString(sum[:]), f[1]) {
		note("Version %s is not ready to download yet (%d %v). Trying again next time.", f[0], code, err)
		return false
	}
	os.Remove(me + ".new")
	os.Remove(me + ".old")
	if err = os.WriteFile(me+".new", b, 0o755); err == nil {
		if err = os.Rename(me, me+".old"); err == nil {
			if err = os.Rename(me+".new", me); err == nil {
				note("Updated to version %s.", f[0])
				if err = restart(me); err == nil {
					return true
				}
				os.Remove(me)
			}
			os.Rename(me+".old", me)
		}
	}
	os.Remove(me + ".new")
	note("The new version could not be put in place: %v", err)
	failed += " A new version of WuWa Map is out, but it could not replace this one. Move WuWa Map.exe to your desktop and open it again."
	return false
}

/* ---------- Small helpers ---------- */

func exists(p string) bool { _, err := os.Stat(p); return err == nil }
func hasFile(p string) bool {
	s, err := os.Stat(p)
	return err == nil && !s.IsDir() && s.Size() > 0
}

// Writes a file in one step, so the page never reads half of one.
func put(path string, b []byte) (err error) {
	if err = os.WriteFile(path+".new", b, 0o644); err != nil {
		return
	}
	for n := 0; n < 20; n++ {
		if err = os.Rename(path+".new", path); err == nil {
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
	return
}

type note1 struct {
	App      int       `json:"app"`
	Busy     bool      `json:"busy"`
	Pct      int       `json:"pct"`
	At       int64     `json:"at"`
	Stamp    string    `json:"stamp"`
	Text     string    `json:"text"`
	Error    string    `json:"error"`
	Keeps    string    `json:"keeps"`
	Floors   string    `json:"floors"`
	Door     *doorNote `json:"door,omitempty"`
	Browsers []string  `json:"browsers,omitempty"`
	Browser  string    `json:"browser"`
	Helper   bool      `json:"helper"`
}

var (
	telling sync.Mutex
	again   func()
	helping bool // Whether the program is there for the miniplayer.
)

// Leaves the last note again, with what is new since then.
func tellAgain() {
	telling.Lock()
	f := again
	telling.Unlock()
	if f != nil {
		f()
	}
}

// Leaves a note for the page about how far the download is.
func tell(text string, pct int, busy bool, bad string, now bool) {
	if !now && time.Since(lastTell) < 1500*time.Millisecond {
		return
	}
	telling.Lock()
	defer telling.Unlock()
	lastTell, again = time.Now(), func() { tell(text, pct, busy, bad, true) }
	b, _ := json.Marshal(note1{app, busy, pct, time.Now().Unix(), stamp, text, bad, keeps, floorsAt, door, browserNames(), using, helping})
	put(filepath.Join(data, "status.js"), []byte("WUWA_STATUS("+string(b)+");"))
}

func request(method, url string, body io.Reader) *http.Request {
	r, err := http.NewRequest(method, url, body)
	if err != nil {
		panic(err)
	}
	r.Header.Set("User-Agent", fmt.Sprintf("wuwa-private-map/%d.0", app))
	return r
}
func do(c *http.Client, r *http.Request) ([]byte, *http.Response, error) {
	a, err := c.Do(r)
	if err != nil {
		return nil, nil, err
	}
	defer a.Body.Close()
	b, err := io.ReadAll(a.Body)
	return b, a, err
}
func fetch(c *http.Client, url string) ([]byte, int, error) {
	b, a, err := do(c, request("GET", url, nil))
	if a == nil {
		return b, 0, err
	}
	return b, a.StatusCode, err
}

var errSlow = errors.New("The site asked us to slow down. The rest will continue next time you open WuWa Map.")
var errLost = errors.New("The connection keeps failing. The rest will continue next time you open WuWa Map.")

type notThere struct{ s string }

func (e notThere) Error() string { return e.s }

func getText(url string) (string, error) {
	name := strings.SplitN(strings.TrimPrefix(url, "https://"), "/", 2)[0]
	for n := 1; ; n++ {
		b, code, err := fetch(client, url)
		if err != nil {
			note("%s: %v", url, err)
			if n >= 3 {
				return "", fmt.Errorf("No connection to %s.", name)
			}
		} else if code >= 200 && code < 300 {
			return string(b), nil
		} else if code == 404 {
			return "", notThere{fmt.Sprintf("%s answered 404 for %s", name, url)}
		} else if n >= 3 || code < 500 {
			return "", fmt.Errorf("%s answered %d for %s", name, code, url)
		}
		time.Sleep(2 * time.Second)
	}
}

var scriptRe = regexp.MustCompile(`/_nuxt/[A-Za-z0-9_.-]+\.js`)

func scripts(s string) (out []string) {
	seen := map[string]bool{}
	for _, m := range scriptRe.FindAllString(s, -1) {
		if !seen[m] {
			seen[m] = true
			out = append(out, m)
		}
	}
	return
}

/* ---------- Regions ---------- */

type region struct {
	ID, Name, Page, List, Pics       string
	Size, StartX, StartY, XOff, YOff int64
	Max, Coarse, Fine, Zoom          int
	Step                             string
	Flat                             bool
	X0, Y1                           int
}

func (r *region) dir() string { return filepath.Join(data, r.ID) }

// What is saved about a region that is ready. The page reads this too.
type info struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Size    int64    `json:"size"`
	StartX  int64    `json:"startX"`
	StartY  int64    `json:"startY"`
	XOff    int64    `json:"xOff"`
	YOff    int64    `json:"yOff"`
	MinZoom int      `json:"minZoom"`
	MaxZoom int      `json:"maxZoom"`
	Fine    int      `json:"fine"`
	Coarse  int      `json:"coarse"`
	Blocks  []string `json:"blocks"`
	Look    int      `json:"look"`
	Chunk   string   `json:"chunk"`
	Date    string   `json:"date"`
	Flat    bool     `json:"flat,omitempty"`
	X0      int      `json:"x0,omitempty"`
	Y1      int      `json:"y1,omitempty"`
	Icons   string   `json:"icons,omitempty"`
	Stamp   string   `json:"stamp"`
}

// id | name | page | marker list | picture folder | size | startX | startY | offsetX | offsetY | most zoom
const table = `huanglong|Huanglong|/map|map-marks|tiles|5950|1700|1700|0|0|6
rinascita|Rinascita|/map/rinascita|map-rinscita|rinascita-tiles|5100|695|460|66431263|38600000|6
riccioli-island|Riccioli Islands|/map/riccioli-island|map-riccioli|riccioli-tiles|2550|695|460|66551263|26850000|6
beohr-waters|Beohr Waters|/map/beohr-waters|map-beohr|beohr-tiles|3750|695|460|86031263|72900000|4
septimont|Septimont|/map/septimont|map-septimont|septimont-tiles|4250|695|460|108990000|98129000|5
sanguis|Sanguis Plateaus|/map/sanguis|map-sanguis|sanguis-tiles|3400|695|460|108880000|129000000|5
lahai-roi|Lahai-Roi|/map/lahai-roi|map-lahai-roi|lahai-roi-tiles|9350|5950|11050|0|0|6
dimmr-plains|Dimmr Plains|/map/dimmr-plains|map-dimmr-plains|dimmr-plains-tiles|6800|1700|1700|0|0|6
roya-frostlands|Roya Frostlands|/map/roya-frostlands|map-roya-frostlands|roya-frostlands-tiles|13600|5100|11900|0|0|5
mengzhou|Mengzhou: Land of Xuanfang|/map/mengzhou|map-mengzhou|mengzhou-tiles|13700|11080|3420|0|0|6
simulacrum-nexus|Simulacrum Nexus of Mengzhou|/map/simulacrum-nexus|map-simulacrum-nexus|simulacrum-nexus-tiles|3400|1700|1700|0|0|4
tethys-deep|Tethys' Deep|/map/tethys-deep|map-tethys|tethys-tiles|2550|1700|850|0|0|4
vault-underground|Vault Underground|/map/vault-underground|map-vault|vault-tiles|2550|-850|850|0|0|4
avinoleum|Avinoleum|/map/avinoleum|map-avinoleum|avinoleum-tiles|3400|1700|1700|0|0|4
fabricatorium|Fabricatorium of the Deep|/map/fabricatorium|map-fabricatorium|fabricatorium-tiles|13600|5940|1700|0|0|6
chronorift-metropolis|Chronorift Metropolis|/map/chronorift-metropolis|map-chronorift-metropolis|chronorift-metropolis-tiles|1700|850|850|0|0|4`

var plainRe = regexp.MustCompile(`^[a-z0-9-]+$`)

func readRow(line string) *region {
	f := strings.Split(strings.TrimSpace(line), "|")
	if len(f) != 11 || !plainRe.MatchString(f[0]) || !plainRe.MatchString(f[4]) {
		return nil
	}
	n := [6]int64{}
	for i := range n {
		v, err := strconv.ParseInt(f[5+i], 10, 64)
		if err != nil {
			return nil
		}
		n[i] = v
	}
	if n[0] <= 0 || n[5] < 2 || n[5] > 7 {
		return nil
	}
	return &region{ID: f[0], Name: f[1], Page: f[2], List: f[3], Pics: f[4], Size: n[0], StartX: n[1], StartY: n[2], XOff: n[3], YOff: n[4], Max: int(n[5])}
}
func known() {
	for _, l := range strings.Split(table, "\n") {
		rows = append(rows, readRow(l))
	}
}
func officialDirs() (out []string) {
	l, _ := filepath.Glob(filepath.Join(data, "official-*"))
	for _, d := range l {
		if readInfo(filepath.Base(d)) != nil {
			out = append(out, filepath.Base(d))
		}
	}
	return
}

// Gives the information of a region that is ready, or nil.
func readInfo(id string) *info {
	b, err := os.ReadFile(filepath.Join(data, id, "info.txt"))
	i := &info{}
	if err != nil || json.Unmarshal(b, i) != nil || i.Look != 4 {
		return nil
	}
	return i
}
func saveInfo(r *region, zoom int, blocks []string, chunk string) error {
	if blocks == nil {
		blocks = []string{}
	}
	now := time.Now().UTC()
	i := info{ID: r.ID, Name: r.Name, Size: r.Size, StartX: r.StartX, StartY: r.StartY, XOff: r.XOff, YOff: r.YOff, MinZoom: 2, MaxZoom: zoom, Fine: r.Fine, Coarse: r.Coarse,
		Blocks: blocks, Look: 4, Chunk: chunk, Date: now.Format("2006-01-02"), Flat: r.Flat, X0: r.X0, Y1: r.Y1, Stamp: strconv.FormatInt(now.UnixNano(), 10)}
	if r.Flat {
		i.Icons = kuroStatic
	}
	b, _ := json.Marshal(i)
	if err := put(filepath.Join(r.dir(), "info.txt"), b); err != nil {
		return err
	}
	saveList()
	return nil
}
func saveList() {
	all := [][]byte{}
	for _, r := range rows {
		if i := readInfo(r.ID); i != nil {
			b, _ := json.Marshal(i)
			all = append(all, b)
		}
	}
	stamp = strconv.FormatInt(time.Now().UnixNano(), 10)
	put(filepath.Join(data, "regions.js"), []byte("WUWA_REGIONS(["+string(bytes.Join(all, []byte(",")))+"]);"))
	tell("", 0, true, "", true)
}

// Works out the settings of a region that is new on the site.
func findNew(pg, name string, chunks map[string]string) *region {
	id := pg[strings.LastIndex(pg, "/")+1:]
	t, err := getText(base + pg)
	if err != nil {
		return nil
	}
	js := ""
	for _, s := range scripts(t) {
		if t, err := getText(base + s); err == nil && regexp.MustCompile(`tileUrl\s*:`).MatchString(t) {
			js = t
			break
		}
	}
	folder := regexp.MustCompile("tileUrl\\s*:\\s*['\"`](?:https://wuthering\\.gg)?/?([a-z0-9-]+)/\\{z\\}").FindStringSubmatch(js)
	if folder == nil {
		return nil
	}
	v := map[string]int64{"xOffset": 0, "yOffset": 0, "maxZoom": 4}
	for _, k := range []string{"mapSize", "mapStartX", "mapStartY", "xOffset", "yOffset", "maxZoom"} {
		if m := regexp.MustCompile(`\b` + k + `["']?\s*[:=]\s*(-?[0-9.]+(?:e[0-9]+)?)`).FindStringSubmatch(js); m != nil {
			if f, err := strconv.ParseFloat(m[1], 64); err == nil {
				v[k] = int64(f)
			}
		}
	}
	for _, k := range []string{"mapSize", "mapStartX", "mapStartY"} {
		if _, ok := v[k]; !ok {
			return nil
		}
	}
	list := "map-" + id
	if chunks[list] == "" {
		if m := regexp.MustCompile(`data/en/(map-[a-z0-9-]+)\.json`).FindStringSubmatch(js); m != nil {
			list = m[1]
		}
	}
	return readRow(fmt.Sprintf("%s|%s|%s|%s|%s|%d|%d|%d|%d|%d|%d", id, name, pg, list, folder[1], v["mapSize"], v["mapStartX"], v["mapStartY"], v["xOffset"], v["yOffset"], v["maxZoom"]))
}

/* ---------- Downloading ---------- */

type job struct {
	key, url, file string
	have           bool
}
type answer struct {
	job
	code  int
	bytes []byte
	head  http.Header
}

// Asks for up to four files at once and gives the answers in order.
func ask(jobs []job, prepare func(*http.Request, job)) []answer {
	out := make([]answer, len(jobs))
	done := make(chan int)
	for i, j := range jobs {
		go func() {
			defer func() { done <- i }()
			out[i].job = j
			r := request("GET", j.url, nil)
			prepare(r, j)
			if b, a, err := do(client, r); err == nil {
				out[i].code, out[i].bytes, out[i].head = a.StatusCode, b, a.Header
			}
		}()
	}
	for range jobs {
		<-done
	}
	return out
}

func lines(path string) map[string]bool {
	m := map[string]bool{}
	b, _ := os.ReadFile(path)
	for _, l := range strings.Fields(string(b)) {
		m[l] = true
	}
	return m
}
func add(path, line string) {
	if f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644); err == nil {
		f.WriteString(line + "\n")
		f.Close()
	}
}

// Downloads the pictures of some zoom levels, four at a time. Gives how many were new or changed.
// A picture that is already here is never downloaded again. With check, only the 16 widest pictures are asked about,
// and closer ones only below a picture that really changed.
func savePictures(r *region, from, to int, check bool) (int, error) {
	tiles, skipFile, movedFile := filepath.Join(r.dir(), "tiles"), filepath.Join(r.dir(), "no-picture.txt"), filepath.Join(r.dir(), "changed.txt")
	skip, moved, gone := lines(skipFile), map[string]bool{}, map[string]bool{}
	if check {
		moved = lines(movedFile)
	}
	fresh, kept, bad, seen, total := 0, 0, 0, 0, 0
	for z := 2; z <= to; z++ {
		total += 1 << (2 * z)
	}
	for z := 2; z <= to; z++ {
		jobs := []job{}
		for x := 0; x < 1<<z; x++ {
			col := filepath.Join(tiles, strconv.Itoa(z), strconv.Itoa(x))
			if err := os.MkdirAll(col, 0o755); err != nil {
				return fresh, err
			}
			for y := 0; y < 1<<z; y++ {
				key, up := fmt.Sprintf("%d/%d/%d", z, x, y), fmt.Sprintf("%d/%d/%d", z-1, x>>1, y>>1)
				file := filepath.Join(col, strconv.Itoa(y)+".png")
				have, again := hasFile(file), check && (z == 2 || moved[up])
				switch {
				case have && !again:
					kept++
					seen++
				case !have && (gone[up] || skip[key] && !again): // Nothing on the wider picture means nothing on its close-ups.
					gone[key] = true
					seen++
				case z < from:
					seen++
				default:
					jobs = append(jobs, job{key, base + "/" + r.Pics + "/" + key + ".png", file, have})
				}
			}
		}
		for len(jobs) > 0 {
			n := min(4, len(jobs))
			batch := jobs[:n]
			jobs = jobs[n:]
			for _, a := range ask(batch, func(q *http.Request, j job) {
				if s, err := os.Stat(j.file); j.have && err == nil {
					q.Header.Set("If-Modified-Since", s.ModTime().UTC().Format(http.TimeFormat))
				}
			}) {
				when, werr := http.ParseTime(a.head.Get("Last-Modified"))
				switch {
				case a.code == 200 && strings.HasPrefix(a.head.Get("Content-Type"), "image/") && len(a.bytes) > 0:
					bad = 0
					seen++
					if a.have {
						if old, _ := os.ReadFile(a.file); bytes.Equal(old, a.bytes) {
							if werr == nil {
								os.Chtimes(a.file, when, when)
							}
							kept++
							continue
						}
					}
					if check {
						moved[a.key] = true
						add(movedFile, a.key)
					}
					if err := put(a.file, a.bytes); err != nil {
						return fresh, err
					}
					if werr == nil {
						os.Chtimes(a.file, when, when)
					}
					fresh++
				case a.code == 304:
					kept++
					bad = 0
					seen++
				case a.code == 404 || a.code == 200:
					if !a.have {
						gone[a.key] = true
						if !skip[a.key] {
							skip[a.key] = true
							add(skipFile, a.key)
						}
					}
					bad = 0
					seen++
				case a.code == 403 || a.code == 429:
					note("%s answered %d", a.url, a.code)
					return fresh, errSlow
				default:
					if bad++; bad >= 12 {
						return fresh, errLost
					}
					time.Sleep(500 * time.Millisecond)
					jobs = append(jobs, a.job)
				}
			}
			tell("Downloading "+r.called()+r.Step, min(100, 100*seen/total), true, "", false)
		}
	}
	note("    %d downloaded, %d already here", fresh, kept)
	return fresh, nil
}

// Downloads a list of files. Files that exist are skipped, or with check only fetched if they changed.
// Gives the files that are not on the site, and how many were new.
func saveFiles(list []job, label string, check bool) (none []job, fresh int, err error) {
	jobs, bad, done := []job{}, 0, 0
	for _, j := range list {
		if check || !exists(j.file) {
			jobs = append(jobs, j)
		}
	}
	total := max(1, len(jobs))
	for len(jobs) > 0 {
		n := min(4, len(jobs))
		batch := jobs[:n]
		jobs = jobs[n:]
		for _, a := range ask(batch, func(q *http.Request, j job) {
			if b, err := os.ReadFile(j.file); err == nil {
				q.Header.Set("If-None-Match", fmt.Sprintf(`"%X"`, md5.Sum(b)))
			}
		}) {
			switch {
			case a.code == 200 && len(a.bytes) > 0:
				os.MkdirAll(filepath.Dir(a.file), 0o755)
				if err = put(a.file, a.bytes); err != nil {
					return
				}
				fresh++
				done++
				bad = 0
			case a.code == 304:
				done++
				bad = 0
			case a.code == 404:
				none = append(none, a.job)
				done++
				bad = 0
			case a.code == 403 || a.code == 429:
				note("%s answered %d", a.url, a.code)
				return none, fresh, errSlow
			default:
				if bad++; bad >= 12 {
					return none, fresh, errLost
				}
				time.Sleep(500 * time.Millisecond)
				jobs = append(jobs, a.job)
			}
		}
		tell(label, min(100, 100*done/total), true, "", false)
	}
	return
}

// Packs pictures into one file that the page can read.
func pack(path, id, part string, keys []string, tiles string) error {
	b := bytes.Buffer{}
	b.WriteString(`WUWA_LOOK("` + id + `","` + part + `",{`)
	for i, k := range keys {
		pic, err := os.ReadFile(filepath.Join(tiles, filepath.FromSlash(k)+".png"))
		if err != nil {
			return err
		}
		if i > 0 {
			b.WriteByte(',')
		}
		b.WriteString(`"` + k + `":"` + base64.StdEncoding.EncodeToString(pic) + `"`)
	}
	b.WriteString("});")
	return put(path, b.Bytes())
}

// The pictures the tracker compares your minimap to: the wide ones in one file, close-ups in groups of 4 by 4. Gives the groups.
func saveLook(r *region) ([]string, error) {
	look, tiles := filepath.Join(r.dir(), "look"), filepath.Join(r.dir(), "tiles")
	os.MkdirAll(look, 0o755)
	os.Remove(filepath.Join(r.dir(), "look.js"))
	here := func(z, x0, y0, n int) (out []string) {
		for x := x0; x < x0+n; x++ {
			for y := y0; y < y0+n; y++ {
				if k := fmt.Sprintf("%d/%d/%d", z, x, y); hasFile(filepath.Join(tiles, filepath.FromSlash(k)+".png")) {
					out = append(out, k)
				}
			}
		}
		return
	}
	list, groups := here(r.Coarse, 0, 0, 1<<r.Coarse), []string{}
	if len(list) == 0 {
		return nil, notThere{"No pictures were found for " + r.called() + "."}
	}
	if err := pack(filepath.Join(look, "c.js"), r.ID, "c", list, tiles); err != nil {
		return nil, err
	}
	if r.Fine == r.Coarse {
		return groups, nil
	}
	for gx := 0; gx*4 < 1<<r.Fine; gx++ {
		for gy := 0; gy*4 < 1<<r.Fine; gy++ {
			if l := here(r.Fine, gx*4, gy*4, 4); len(l) > 0 {
				g := fmt.Sprintf("%d-%d", gx, gy)
				if err := pack(filepath.Join(look, "f-"+g+".js"), r.ID, "f-"+g, l, tiles); err != nil {
					return nil, err
				}
				groups = append(groups, g)
			}
		}
	}
	return groups, nil
}

var marksRe, picRe = regexp.MustCompile(`","([A-Za-z0-9+/=]*)"\)`), regexp.MustCompile(`UnlockMarkPic["']?\s*:\s*["']([A-Za-z0-9_.-]+\.png)["']`)
var iconRe = regexp.MustCompile(`^[A-Za-z0-9_./-]+\.(png|webp|jpg)$`)

// The pictures of the marker types that a region from the official map really has.
func officialIcons(r *region) (out []string) {
	f := strings.Split(r.ID, "-")
	b, err := os.ReadFile(filepath.Join(r.dir(), "position.json"))
	if err != nil || len(f) != 3 {
		return
	}
	var types []struct {
		Icon  string `json:"icon"`
		Spots []struct {
			Country num `json:"countryId"`
		} `json:"location"`
	}
	if json.Unmarshal(b, &types) != nil {
		note("  The official marker list could not be read for its icons.")
		return
	}
	for _, t := range types {
		p := strings.TrimLeft(t.Icon, "/")
		if !iconRe.MatchString(p) || strings.Contains(p, "..") {
			continue
		}
		for _, s := range t.Spots {
			if s.Country.String() == f[1] {
				out = append(out, p)
				break
			}
		}
	}
	return
}

var mapIcon = regexp.MustCompile(`^SP_Icon(Monster|RedMonster|Map)`)

// The marker icons from wuthering.gg.
func saveIcons() error {
	dir := filepath.Join(data, "icons")
	os.MkdirAll(dir, 0o755)
	noFile := filepath.Join(dir, "none.txt")
	no, seen, list := lines(noFile), map[string]bool{}, []job{}
	place := func(n string, other bool) job {
		w := "items"
		if mapIcon.MatchString(n) != other {
			w = "mapicons"
		}
		return job{key: n, url: base + "/images/" + w + "/" + n, file: filepath.Join(dir, n)}
	}
	for _, r := range rows {
		// The official map names its own pictures. The page finds them with _ in place of /.
		for _, p := range officialIcons(r) {
			if n := strings.ReplaceAll(p, "/", "_"); !seen[n] && !no[n] {
				seen[n] = true
				list = append(list, job{key: n, url: kuroStatic + "/" + p, file: filepath.Join(dir, n)})
			}
		}
		b, _ := os.ReadFile(filepath.Join(r.dir(), "markers.js"))
		m := marksRe.FindSubmatch(b)
		if m == nil {
			continue
		}
		t, _ := base64.StdEncoding.DecodeString(string(m[1]))
		for _, p := range picRe.FindAllSubmatch(t, -1) {
			if n := string(p[1]); !seen[n] && !no[n] {
				seen[n] = true
				list = append(list, place(n, false))
			}
		}
	}
	miss, _, err := saveFiles(list, "Downloading icons", false)
	if err != nil || len(miss) == 0 {
		return err
	}
	again := []job{}
	for _, j := range miss {
		if strings.HasPrefix(j.url, kuroStatic) && !strings.HasPrefix(j.url, base+"/images/") {
			add(noFile, j.key)
		} else {
			again = append(again, place(j.key, true))
		}
	}
	miss, _, err = saveFiles(again, "Downloading icons", false)
	for _, j := range miss {
		add(noFile, j.key)
	}
	return err
}

/* ---------- The official map ---------- */

// A number that may be written as text or be missing.
type num struct {
	v  float64
	ok bool
}

func (n *num) UnmarshalJSON(b []byte) error {
	v, err := strconv.ParseFloat(strings.Trim(string(bs(b)), `"`), 64)
	n.v, n.ok = v, err == nil
	return nil
}
func (n num) String() string {
	if !n.ok {
		return ""
	}
	return strconv.FormatInt(int64(n.v), 10)
}

type spot struct {
	Name     string `json:"name"`
	State    num    `json:"stateId"`
	X        num    `json:"xPosition"`
	Y        num    `json:"yPosition"`
	Children []spot `json:"children"`
}

var kuroSeen = map[string]bool{"1": true, "3": true, "4": true, "900": true}
var kuroNames = map[string]string{"5": "Sierra Buffalo"}

// Regions that wuthering.gg does not have yet come from the official map (kurobbs.com). One picture there covers 850 m.
func addOfficial() error {
	q := request("POST", kuroAPI+"/map/core/config/getMapResource", strings.NewReader("{}"))
	q.Header.Set("Content-Type", "application/json; charset=utf-8")
	b, _, err := do(client, q)
	if err != nil {
		note("%v", err)
		return errors.New("no connection")
	}
	m := regexp.MustCompile(`"data"\s*:\s*"([A-Fa-f0-9]{32})"`).FindSubmatch(b)
	if m == nil {
		note("The official map said: %.300s", b)
		return errors.New("the official map did not give its version")
	}
	v := string(m[1])
	kuroVer = v
	t, err := getText(kuroStatic + "/mcmap/country/" + v + "/country.json")
	if err != nil {
		return err
	}
	var countries []struct {
		ID    num    `json:"countryId"`
		Areas []spot `json:"countrys"`
	}
	if err = json.Unmarshal([]byte(t), &countries); err != nil {
		return fmt.Errorf("the list of regions could not be read (%v)", err)
	}
	// The names and middles of all sub-areas, and of the smaller places in them.
	middles := [][5]any{}
	for _, c := range countries {
		for _, area := range c.Areas {
			if area.X.ok && area.Y.ok && area.State.ok {
				small := [][2]float64{}
				for _, s := range area.Children {
					if s.X.ok && s.Y.ok && s.State.String() == area.State.String() {
						small = append(small, [2]float64{s.X.v / 100, s.Y.v / 100})
					}
				}
				middles = append(middles, [5]any{area.Name, area.State.String(), area.X.v / 100, area.Y.v / 100, small})
			}
		}
	}
	if b, err := json.Marshal(middles); err == nil {
		put(filepath.Join(data, "sub-middles.js"), []byte("WUWA_MIDDLES("+string(b)+");"))
	}
	type place struct{ country, state string }
	at, order, states := map[place][][2]int{}, []place{}, map[string]int{}
	for _, c := range countries {
		for _, area := range c.Areas {
			for _, s := range append([]spot{area}, area.Children...) {
				if s.State.ok {
					kuroStates[s.State.String()] = true
				}
			}
		}
		if kuroSeen[c.ID.String()] || !c.ID.ok {
			continue
		}
		for _, area := range c.Areas {
			for _, s := range append([]spot{area}, area.Children...) {
				if !s.X.ok || !s.Y.ok {
					continue
				}
				if !s.State.ok {
					s.State = area.State
				}
				k := place{c.ID.String(), s.State.String()}
				if at[k] == nil {
					order = append(order, k)
					states[k.country]++
				}
				at[k] = append(at[k], [2]int{int(math.Floor(s.X.v/100/850)) + 1, int(math.Ceil(-s.Y.v / 100 / 850))})
			}
		}
	}
	sort.Slice(order, func(i, j int) bool { return order[i].country+"|"+order[i].state < order[j].country+"|"+order[j].state })
	for _, k := range order {
		if err := addPlace(k.country, k.state, v, states[k.country] > 1, at[k]); err != nil {
			return err
		}
	}
	return nil
}

func addPlace(country, state, v string, many bool, at [][2]int) error {
	id, name := "official-"+country+"-"+state, kuroNames[country]
	if name == "" {
		name = "New region " + country
	}
	if many && state != "8" {
		name += " (map " + state + ")"
	}
	x0, x1, y0, y1 := at[0][0], at[0][0], at[0][1], at[0][1]
	for _, p := range at {
		x0, x1, y0, y1 = min(x0, p[0]), max(x1, p[0]), min(y0, p[1]), max(y1, p[1])
	}
	x0, x1, y0, y1 = x0-2, x1+2, y0-2, y1+2
	z := 2
	for 1<<z < max(x1-x0, y1-y0)+1 {
		z++
	}
	if z > 6 {
		return errors.New(name + " is larger than expected")
	}
	// Keep an earlier starting corner, so saved positions and pins stay right when the region grows.
	old := readInfo(id)
	if old != nil && old.X0 <= x0 && old.Y1 >= y1 && 1<<old.Coarse >= max(x1-old.X0, old.Y1-y0)+1 {
		x0, y1, z = old.X0, old.Y1, old.Coarse
	}
	r := &region{ID: id, Name: name, Size: 850 << z, StartX: int64(-(x0 - 1) * 850), StartY: int64(y1 * 850), Max: z + 2, Coarse: z, Fine: z + 1, Flat: true, X0: x0, Y1: y1}
	rows = append(rows, r)
	chunk := fmt.Sprintf("%s|%d|%d", v, x1, y0)
	if old != nil && old.Chunk == chunk {
		saveList()
		return nil
	}
	note("  %s (official map)", name)
	dir, label := r.dir(), "Downloading "+name
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	if _, _, err := saveFiles([]job{
		{url: kuroStatic + "/mcmap/position/" + state + "/position.json", file: filepath.Join(dir, "position.json")},
		{url: kuroStatic + "/mcmap/catalog/" + v + "/" + state + "/catalog.json", file: filepath.Join(dir, "catalog.json")}}, label, true); err != nil {
		return err
	}
	list := []job{}
	for x := x0; x <= x1; x++ {
		for y := y0; y <= y1; y++ {
			key := fmt.Sprintf("%d/%d/%d", z, x-x0, y1-y)
			list = append(list, job{key: key, url: fmt.Sprintf("%s/mcmap/tiles/%s/%s/%s_%d_%d.png", kuroStatic, v, state, state, x, y), file: filepath.Join(dir, "tiles", filepath.FromSlash(key)+".png")})
		}
	}
	miss, fresh, err := saveFiles(list, label, true)
	if err != nil {
		return err
	}
	note("    %d downloaded, %d already here", fresh, len(list)-len(miss)-fresh)
	look, groups := filepath.Join(dir, "look"), []string{}
	os.MkdirAll(look, 0o755)
	for _, j := range list {
		if hasFile(j.file) {
			g := strings.ReplaceAll(j.key[strings.Index(j.key, "/")+1:], "/", "-")
			if err := pack(filepath.Join(look, "f-"+g+".js"), id, "f-"+g, []string{j.key}, filepath.Join(dir, "tiles")); err != nil {
				return err
			}
			groups = append(groups, g)
		}
	}
	if len(groups) == 0 {
		return errors.New(name + " has no pictures yet")
	}
	text := func(n string) string {
		b, _ := os.ReadFile(filepath.Join(dir, n+".json"))
		return base64.StdEncoding.EncodeToString(b)
	}
	if err := put(filepath.Join(dir, "markers.js"), []byte(`WUWA_MARKERS("`+id+`",{"country":`+country+`,"position":"`+text("position")+`","catalog":"`+text("catalog")+`"});`)); err != nil {
		return err
	}
	return saveInfo(r, z+2, groups, chunk)
}

/* ---------- Everything together ---------- */

var chunkRe = regexp.MustCompile(`data/en/(map-[a-z0-9-]+)\.json"\s*:\s*\(\)\s*=>[^"]{0,80}"\./([A-Za-z0-9_.-]+\.js)"`)
var linkRe = regexp.MustCompile(`(?s)<a\b[^>]*href="(/map/[a-z0-9-]+)"[^>]*>(.*?)</a>`)
var tagRe = regexp.MustCompile(`<[^>]+>`)

func download() error {
	front, err := getText(base + "/map")
	if err != nil {
		return err
	}
	chunks := map[string]string{}
	for _, s := range scripts(front) {
		js, err := getText(base + s)
		if err != nil {
			return err
		}
		for _, m := range chunkRe.FindAllStringSubmatch(js, -1) {
			chunks[m[1]] = m[2]
		}
		if len(chunks) > 0 {
			break
		}
	}
	if b, err := os.ReadFile(filepath.Join(home, "extra-regions.txt")); err == nil {
		for _, l := range strings.Split(string(b), "\n") {
			if e := readRow(l); e != nil {
				keep := []*region{}
				for _, r := range rows {
					if r.ID != e.ID {
						keep = append(keep, r)
					}
				}
				rows = append(keep, e)
			}
		}
	}
	pages := map[string]bool{}
	for _, r := range rows {
		pages[r.Page] = true
	}
	for _, m := range linkRe.FindAllStringSubmatch(front, -1) {
		p := m[1]
		if pages[p] {
			continue
		}
		pages[p] = true
		name := strings.ReplaceAll(strings.TrimSpace(html.UnescapeString(tagRe.ReplaceAllString(m[2], ""))), "|", " ")
		if name == "" {
			name = p[5:]
		}
		if r := findNew(p, name, chunks); r != nil {
			rows = append(rows, r)
			note("  New region on the site: %s", name)
		} else {
			failed += " " + name + " is new, but could not be read yet."
		}
	}
	if len(chunks) == 0 {
		failed += " The marker lists could not be found. The site may have changed."
	}

	// The newest region first, so it is there quickly. Trouble with it must not stop the rest.
	if err := addOfficial(); err != nil {
		note("  Official map: %v", err)
		failed += " New regions from the official map: " + strings.TrimSuffix(err.Error(), ".") + "."
	}
	have := map[string]bool{}
	for _, r := range rows {
		have[r.ID] = true
	}
	for _, id := range officialDirs() {
		if !have[id] {
			rows = append(rows, &region{ID: id})
		}
	}
	if err := saveSiteIcons(); err != nil {
		note("  Icons from ghzs666.com: %v", err)
		failed += " Some icons could not be downloaded."
	}
	icons := func() {
		if err := saveIcons(); err != nil {
			note("  Icons: %v", err)
			if !strings.Contains(failed, "Some icons") {
				failed += " Some icons could not be downloaded."
			}
		}
	}
	icons()

	// First every region well enough to track you, then the closest view of each.
	for pass := 1; pass <= 2; pass++ {
		for _, r := range rows {
			if strings.HasPrefix(r.ID, "official-") {
				continue
			}
			var err error
			if pass == 1 {
				err = regionBasics(r, chunks[r.List])
			} else {
				err = regionClose(r)
			}
			if nt := (notThere{}); errors.As(err, &nt) {
				note("  %v", err)
				failed += " " + r.called() + " could not be downloaded."
			} else if err != nil {
				return err
			}
		}
		if pass == 1 {
			if err := saveFloors(); err != nil {
				note("  Underground floors: %v", err)
				failed += " The underground floors could not be downloaded completely."
			}
			if err := saveSpots(); err != nil {
				note("  Photo list: %v", err)
				failed += " The list of photos could not be downloaded completely."
			}
			if err := saveBeacons(); err != nil {
				note("  Sub-areas: %v", err)
			}
		}
	}
	icons()
	return nil
}

func regionBasics(r *region, chunk string) error {
	metres := func(z int) float64 { return float64(r.Size) / float64(int(256)<<z) }
	r.Fine = 2
	for r.Fine < r.Max && metres(r.Fine) > 1.7 {
		r.Fine++
	}
	r.Coarse = 2
	for r.Coarse < r.Fine && metres(r.Coarse) > 3.4 {
		r.Coarse++
	}
	r.Zoom = min(r.Max, 5, r.Fine+1)
	old, markFile := readInfo(r.ID), filepath.Join(r.dir(), "markers.js")
	if old != nil && (chunk == "" || old.Chunk == chunk) {
		return nil
	}
	note("  %s", r.Name)
	if err := os.MkdirAll(r.dir(), 0o755); err != nil {
		return err
	}
	changed, mark := false, []byte(`WUWA_MARKERS("`+r.ID+`","");`)
	if chunk != "" {
		raw, err := getText(base + "/_nuxt/" + chunk)
		if err != nil {
			return err
		}
		mark = []byte(`WUWA_MARKERS("` + r.ID + `","` + base64.StdEncoding.EncodeToString([]byte(raw)) + `");`)
		now, _ := os.ReadFile(markFile)
		changed = !bytes.Equal(now, mark)
	} else {
		changed = !exists(markFile)
	}
	if changed && old == nil {
		if err := put(markFile, mark); err != nil {
			return err
		}
	}
	// New markers usually mean new places, so look for changed pictures too.
	check, zoom := old != nil && changed, r.Fine
	if old != nil {
		zoom = old.MaxZoom
	}
	n, err := savePictures(r, 2, zoom, check)
	if err != nil {
		return err
	}
	var groups []string
	if old != nil && n == 0 {
		groups = old.Blocks
	} else if groups, err = saveLook(r); err != nil {
		return err
	}
	if changed {
		if err := put(markFile, mark); err != nil {
			return err
		}
	}
	if err := saveInfo(r, zoom, groups, chunk); err != nil {
		return err
	}
	if check {
		os.Remove(filepath.Join(r.dir(), "changed.txt"))
	}
	return nil
}

func regionClose(r *region) error {
	i := readInfo(r.ID)
	if i == nil || i.MaxZoom >= r.Zoom {
		return nil
	}
	note("  %s, close-up view", r.Name)
	r.Step = " (close-up view)"
	if _, err := savePictures(r, r.Fine+1, r.Zoom, false); err != nil {
		return err
	}
	return saveInfo(r, r.Zoom, i.Blocks, i.Chunk)
}

// The site calls this map Huanglong, but that is the nation; the map is its zone Jinzhou.
func (r *region) called() string {
	if r.ID == "huanglong" {
		return "Jinzhou"
	}
	return r.Name
}
