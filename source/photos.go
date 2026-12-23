package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

// Photos of the places of markers, from the official map. The program fetches one when its marker is clicked, and keeps it.
// data/photos has spots-<state>.js, the numbers that the official map gives its markers, and <number>.json with <number>-1.webp and so on.

const spotForm = "|1" // Raise this when the lists made from the downloads change.

func photoDir() string { return filepath.Join(data, "photos") }

// Lets the page find the official number of a marker by its kind and place.
func saveSpots() error {
	if kuroVer == "" {
		return nil
	}
	os.MkdirAll(photoDir(), 0o755)
	for s := range kuroStates {
		mark := filepath.Join(photoDir(), "spots-"+s+".txt")
		if b, _ := os.ReadFile(mark); string(b) == kuroVer+spotForm {
			continue
		}
		file := filepath.Join(floorDir(), "position-"+s+".json")
		if !exists(file) { // Maps without underground floors.
			if _, _, err := saveFiles([]job{{url: kuroStatic + "/mcmap/position/" + s + "/position.json", file: file}}, "Downloading the list of photos", true); err != nil {
				return err
			}
		}
		b, err := os.ReadFile(file)
		if err != nil {
			continue
		}
		var all []struct {
			ID       string `json:"id"`
			Location []struct {
				ID   string `json:"id"`
				X, Y num
			} `json:"location"`
		}
		if err = json.Unmarshal(b, &all); err != nil {
			return fmt.Errorf("the markers of map %s could not be read (%v)", s, err)
		}
		out, n := map[string][][3]any{}, 0
		for _, t := range all {
			for _, l := range t.Location {
				if l.X.ok && l.Y.ok && photoID.MatchString(l.ID) {
					out[t.ID] = append(out[t.ID], [3]any{l.X.v / 100, l.Y.v / 100, l.ID})
					n++
				}
			}
		}
		if b, err = json.Marshal(out); err != nil {
			return err
		}
		if err = put(filepath.Join(photoDir(), "spots-"+s+".js"), []byte(`WUWA_SPOTS("`+s+`",`+string(b)+");")); err != nil {
			return err
		}
		if err = put(mark, []byte(kuroVer+spotForm)); err != nil {
			return err
		}
		note("  Photo list, map %s: %d markers", s, n)
	}
	return nil
}

// Only pictures from the maker's own servers.
var photoHost = func(u *url.URL) bool {
	return u.Scheme == "https" && strings.HasSuffix(u.Hostname(), ".kurobbs.com")
}

var (
	photoID   = regexp.MustCompile(`^\d{12,22}$`)
	photoTurn sync.Mutex // One at a time, so that quick clicks do not turn into a flood.
	errNoSite = errors.New("no answer")
)

type photoNote struct {
	N  int   `json:"n"`
	At int64 `json:"at"`
}

// Gets the photos of one marker, unless they are here already. Says how many there are.
func photos(id string) (int, error) {
	if !photoID.MatchString(id) {
		return 0, errors.New("not a marker")
	}
	photoTurn.Lock()
	defer photoTurn.Unlock()
	file := filepath.Join(photoDir(), id+".json")
	old := photoNote{}
	if b, err := os.ReadFile(file); err == nil && json.Unmarshal(b, &old) == nil {
		// One without a photo may get one later.
		if old.N > 0 && exists(photoFile(id, 1)) || old.N == 0 && time.Now().Unix()-old.At < 7*24*3600 {
			return old.N, nil
		}
	}
	r := request("POST", kuroAPI+"/map/core/position/getDetailOnline", strings.NewReader("id="+id))
	r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	r.Header.Set("wiki_type", "10") // The number of the map among the sites of its maker.
	b, a, err := do(client, r)
	if err != nil || a.StatusCode != 200 {
		return 0, errNoSite
	}
	var o struct {
		Code int
		Data *struct {
			Content struct {
				Pictures []string `json:"picturesUrl"`
			} `json:"content"`
		}
	}
	if json.Unmarshal(b, &o) != nil {
		return 0, errNoSite
	}
	if o.Code != 200 && o.Code != 2089 { // 2089 is a marker that is gone.
		note("Photo of %s: the official map answered %d", id, o.Code)
		return 0, errNoSite
	}
	n := 0
	if o.Data != nil {
		for _, p := range o.Data.Content.Pictures {
			u, err := url.Parse(p)
			if n == 4 || err != nil || !photoHost(u) {
				continue
			}
			u.RawQuery = "x-oss-process=image/resize,w_1280/format,webp" // Their own way to ask for a small copy.
			b, code, err := fetch(client, u.String())
			if err != nil || code != 200 || !strings.HasPrefix(http.DetectContentType(b), "image/") {
				note("Photo of %s: %s answered %d", id, u.Host, code)
				if n == 0 {
					return 0, errNoSite
				}
				break
			}
			if err = os.MkdirAll(photoDir(), 0o755); err == nil {
				err = put(photoFile(id, n+1), b)
			}
			if err != nil {
				return 0, err
			}
			n++
		}
	}
	b, _ = json.Marshal(photoNote{n, time.Now().Unix()})
	os.MkdirAll(photoDir(), 0o755)
	return n, put(file, b)
}

func photoFile(id string, n int) string {
	return filepath.Join(photoDir(), fmt.Sprintf("%s-%d.webp", id, n))
}
