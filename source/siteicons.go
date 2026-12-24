package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"math"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

var siteFile = regexp.MustCompile(`^[a-f0-9]{24}\.(png|jpg|jpeg|webp)$`)

// The icons of ghzs666.com, for every map it has. Its lists are asked for once a day. Pictures that are here are never asked for again.
func saveSiteIcons() error {
	list, points, tagged := filepath.Join(data, "site-icons.js"), filepath.Join(data, "site-points.js"), filepath.Join(data, "sub-areas.js")
	if s, err := os.Stat(list); err == nil && time.Since(s.ModTime()) < 24*time.Hour && hasFile(points) && hasFile(tagged) {
		return nil
	}
	tell("Checking the icons", 0, true, "", true)
	t, err := getText(siteAPI + "/maps")
	if err != nil {
		return err
	}
	type siteMap struct {
		ID   string `json:"_id"`
		Name string `json:"name_en"`
	}
	var maps []siteMap
	if err = json.Unmarshal([]byte(t), &maps); err != nil {
		return err
	}
	dir := filepath.Join(data, "icons", "site")
	os.MkdirAll(dir, 0o755)
	jobs, entries, seen, extra := []job{}, [][3]string{}, map[string]bool{}, []extraType{}
	tags := newTags()
	for _, m := range append([]siteMap{{"", "Huanglong"}}, maps...) {
		from := siteAPI
		if m.ID != "" {
			from += "?map_id=" + url.QueryEscape(m.ID)
		}
		if t, err = getText(from); err != nil {
			return err
		}
		var groups []struct {
			Resources []struct {
				Name   string `json:"name_en"`
				Own    string `json:"name"`
				Icon   string `json:"icon_url"`
				Points []struct {
					ID   string          `json:"_id"`
					At   [2]num          `json:"coordinates"`
					Area json.RawMessage `json:"area"`
				} `json:"points"`
			} `json:"resources"`
		}
		if err = json.Unmarshal([]byte(t), &groups); err != nil {
			return err
		}
		for _, g := range groups {
			for _, r := range g.Resources {
				for _, p := range r.Points {
					tags.add(m.ID, p.Area, p.At)
				}
				f := strings.TrimPrefix(r.Icon, siteFiles)
				if !siteFile.MatchString(f) {
					continue
				}
				if strings.TrimSpace(r.Name) == "" {
					r.Name = r.Own
				}
				if name := strings.TrimSpace(r.Name); extraTypes[name] {
					e := extraType{m.ID, name, [][3]any{}}
					for _, p := range r.Points {
						if p.At[0].ok && p.At[1].ok {
							e.Points = append(e.Points, [3]any{p.ID, p.At[0].v, p.At[1].v})
						}
					}
					extra = append(extra, e)
				}
				entries = append(entries, [3]string{m.Name, strings.TrimSpace(r.Name), f})
				if !seen[f] {
					seen[f] = true
					jobs = append(jobs, job{key: f, url: siteFiles + f, file: filepath.Join(dir, f)})
				}
			}
		}
		time.Sleep(200 * time.Millisecond)
	}
	miss, fresh, err := saveFiles(jobs, "Downloading icons", false)
	if err != nil {
		return err
	}
	gone := map[string]bool{}
	for _, j := range miss {
		gone[j.key] = true
	}
	here := [][3]string{}
	for _, e := range entries {
		if !gone[e[2]] {
			here = append(here, e)
		}
	}
	if len(here) == 0 {
		return errors.New("the icon list is empty")
	}
	note("  Icons for %d maps: %d entries, %d downloaded, %d missing", len(maps)+1, len(here), fresh, len(miss))
	b, _ := json.Marshal(here)
	if err = put(list, []byte("WUWA_SITE("+string(b)+");")); err != nil {
		return err
	}
	if b, err = json.Marshal(extra); err == nil {
		put(points, []byte("WUWA_EXTRA("+string(b)+");"))
	}
	if b, err = json.Marshal(tags); err == nil {
		put(tagged, []byte("WUWA_TAGS("+string(b)+");"))
	}
	if len(here) > 200 {
		dropCopies()
	}
	myIcons()
	saveList()
	return nil
}

// Which sub-area (like Norfall Barrens) a marker of ghzs666.com is in. The page works out the borders from these.
type tagList struct {
	Names []string                `json:"names"`
	Maps  map[string][][3]float64 `json:"maps"` // Number of the name, latitude, longitude.
	at    map[string]int
}

func newTags() *tagList { return &tagList{[]string{}, map[string][][3]float64{}, map[string]int{}} }

func (t *tagList) add(site string, area json.RawMessage, at [2]num) {
	var a struct {
		Name string `json:"name"`
	}
	if len(area) == 0 || json.Unmarshal(area, &a) != nil || a.Name == "" || !at[0].ok || !at[1].ok {
		return
	}
	n, ok := t.at[a.Name]
	if !ok {
		n = len(t.Names)
		t.at[a.Name] = n
		t.Names = append(t.Names, a.Name)
	}
	r := func(v float64) float64 { return math.Round(v*1e4) / 1e4 }
	t.Maps[site] = append(t.Maps[site], [3]float64{float64(n), r(at[0].v), r(at[1].v)})
}

// Marker types that wuthering.gg does not have. Their places come from ghzs666.com.
var extraTypes = map[string]bool{"Challenge Project": true, "Book fragments/records": true, "Elite Monster": true, "Mica glaze rock": true, "Astrites": true, "Crab Chest": true}

type extraType struct {
	Map    string   `json:"map"`
	Name   string   `json:"name"`
	Points [][3]any `json:"points"` // Id, latitude, longitude.
}

// Version 11 came with smaller copies of these icons in my-icons. They would hide the better ones, so exactly those files are removed.
func dropCopies() {
	dir, n := filepath.Join(home, "my-icons"), 0
	l, _ := os.ReadDir(dir)
	for _, f := range l {
		p := filepath.Join(dir, f.Name())
		b, err := os.ReadFile(p)
		sum := sha256.Sum256(b)
		if err == nil && strings.Contains(copies, hex.EncodeToString(sum[:8])) && os.Remove(p) == nil {
			n++
		}
	}
	if n > 0 {
		note("  Removed %d smaller copies from my-icons", n)
	}
}

// The first 16 characters of the SHA-256 of each of those copies.
const copies = "03d2526f81fbbbfd 0851020e79d9cfb3 0bf5de009b48dc27 13ba2f3a6a650aa2 1a13ec7fec5fd590 1c2fc3cb22725054 230713bb1bc20d9c 284f18d538f562e3 2abc04d3df8f1229 391278cccbf5c420 3a9d4fb722f42bf4 445a2affb79fe19a 48815c636b011a98 4dc1fd29207461f7 4fb0111a904d331c 50b08b4b46e969ed 585dd76117822eac 61c9b5c7770fe0e2 6749c331ec9fd4fe 69336efabe574f23 69a09623c372f510 69f2e3262d4f10d2 702b25af860ef9d4 7b950254419d239e 7e53dcb585d77ff2 81a2c26bb00c10fa 8b545685a5187ead 92ffaf777255fdcd 9ab7b104eb667fc8 a35bff113aac5a3d b22211e081013d08 b34e9cb11ccd58dc b5acf7dab4e6cad1 b5ccf04ebbf87b1f bb7627996b36459c d9422a2c2f79973b e201cbddb26fb7f4 f5563017eee0802f f95ddb8a20ce3f0e fabf40cbaed7aa33 fae41973f7beb9b2 fb47d7c2db84cf9b fe021727dc69708e"
