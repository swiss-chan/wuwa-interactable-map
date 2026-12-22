package main

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"image/png"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

// Underground floors. The official map has see-through pictures of them and says on which floor a marker is.
// Everything goes to data/floors: one <state>.js per official map, and its pictures in <state>/.

var (
	kuroVer    string              // The version of the official map, once it is known.
	kuroStates = map[string]bool{} // All its maps.
	floorsAt   string              // Changes when one of the lists does.
	floorTile  = regexp.MustCompile(`^/(\d+)/[\w-]+/(-?\d+)/(-?\d+)_(-?\d+)\.png$`)
)

type layerArea struct {
	ID     json.RawMessage `json:"id"`
	Name   string          `json:"name"`
	Floors []struct {
		ID    string   `json:"id"`
		Name  string   `json:"name"`
		Tiles []string `json:"tiles"`
	} `json:"floors"`
}

// Raise this when the files made from the downloads change.
const floorForm = "|2"

func floorDir() string { return filepath.Join(data, "floors") }

// Finds out how fresh the lists are that are here already.
func knownFloors() {
	l, _ := filepath.Glob(filepath.Join(floorDir(), "*.js"))
	for _, f := range l {
		if s, err := os.Stat(f); err == nil {
			floorsAt = max(floorsAt, strconv.FormatInt(s.ModTime().UnixMilli(), 10))
		}
	}
}

func saveFloors() error {
	if kuroVer == "" {
		return nil
	}
	os.MkdirAll(floorDir(), 0o755)
	order := []string{}
	for s := range kuroStates {
		order = append(order, s)
	}
	sort.Strings(order)
	for _, s := range order {
		mark := filepath.Join(floorDir(), s+".txt")
		if b, _ := os.ReadFile(mark); string(b) == kuroVer+floorForm {
			continue
		}
		if err := stateFloors(s); err != nil {
			return err
		}
		if err := put(mark, []byte(kuroVer+floorForm)); err != nil {
			return err
		}
	}
	return nil
}

func stateFloors(state string) error {
	const label = "Downloading underground floors"
	in := func(n string) string { return filepath.Join(floorDir(), n+"-"+state+".json") }
	// The main world's markers are here already when the newest region is, so this only asks whether they changed.
	if l, _ := filepath.Glob(filepath.Join(data, "official-*-"+state, "position.json")); len(l) > 0 && !exists(in("position")) {
		if b, err := os.ReadFile(l[0]); err == nil {
			put(in("position"), b)
		}
	}
	miss, _, err := saveFiles([]job{{url: kuroStatic + "/mcmap/layer/" + kuroVer + "/" + state + "/layer.json", file: in("layer")}}, label, true)
	if err != nil || len(miss) > 0 {
		return err
	}
	b, _ := os.ReadFile(in("layer"))
	var layers []layerArea
	if err := json.Unmarshal(b, &layers); err != nil {
		return fmt.Errorf("the floors of map %s could not be read (%v)", state, err)
	}
	if len(layers) == 0 {
		return nil
	}
	if _, _, err = saveFiles([]job{{url: kuroStatic + "/mcmap/position/" + state + "/position.json", file: in("position")}}, label, true); err != nil {
		return err
	}

	type floor struct {
		N     string   `json:"n"`
		Name  string   `json:"name"`
		Tiles [][4]any `json:"tiles"` // Column, row, file, shape.
	}
	type area struct {
		ID     string  `json:"id"`
		Name   string  `json:"name"`
		Floors []floor `json:"floors"`
	}
	areas, list, names := []area{}, []job{}, map[string]bool{}
	for _, l := range layers {
		a := area{ID: strings.Trim(string(l.ID), `"`), Name: l.Name}
		if _, err := strconv.Atoi(a.ID); err != nil {
			note("  Unknown underground area: %.60s", a.ID)
			continue
		}
		for _, f := range l.Floors {
			o := floor{Name: f.Name, Tiles: [][4]any{}}
			o.N, _, _ = strings.Cut(f.ID, "/")
			seen := map[string]bool{}
			for _, t := range f.Tiles {
				if seen[t] {
					continue
				}
				seen[t] = true
				m := floorTile.FindStringSubmatch(t)
				if m == nil {
					note("  Unknown floor picture: %.120s", t)
					continue
				}
				x, _ := strconv.Atoi(m[3])
				y, _ := strconv.Atoi(m[4])
				name := fmt.Sprintf("%s_%s_%d_%d", m[1], m[2], x, y)
				for names[name+".png"] { // Two pictures can share a square.
					name += "b"
				}
				name += ".png"
				names[name] = true
				o.Tiles = append(o.Tiles, [4]any{x, y, name, ""})
				list = append(list, job{key: name, url: kuroStatic + "/mcmap/tiles/" + kuroVer + "/" + state + t, file: filepath.Join(floorDir(), state, name)})
			}
			if len(o.Tiles) > 0 {
				a.Floors = append(a.Floors, o)
			}
		}
		if len(a.Floors) > 0 {
			areas = append(areas, a)
		}
	}
	none, fresh, err := saveFiles(list, label, true)
	if err != nil {
		return err
	}
	note("  Underground, map %s: %d areas, %d pictures, %d new, %d missing", state, len(areas), len(list), fresh, len(none))

	for _, a := range areas {
		for _, f := range a.Floors {
			for i := range f.Tiles {
				f.Tiles[i][3] = shapeOf(filepath.Join(floorDir(), state, f.Tiles[i][2].(string)))
			}
		}
	}
	// The tracker gets its own copy of the pictures, one file for each area.
	for _, a := range areas {
		pics := map[string]string{}
		for _, f := range a.Floors {
			for _, t := range f.Tiles {
				if b, err := os.ReadFile(filepath.Join(floorDir(), state, t[2].(string))); err == nil {
					pics[t[2].(string)] = base64.StdEncoding.EncodeToString(b)
				}
			}
		}
		b, _ := json.Marshal(pics)
		if err := put(filepath.Join(floorDir(), state, "look-"+a.ID+".js"), []byte(`WUWA_LOOK("cave`+state+`","`+a.ID+`",`+string(b)+");")); err != nil {
			return err
		}
	}
	types, err := floorMarkers(in("position"))
	if err != nil {
		note("  Underground markers, map %s: %v", state, err)
	}
	out, err := json.Marshal(map[string]any{"areas": areas, "types": types})
	if err != nil {
		return err
	}
	if err = put(filepath.Join(floorDir(), state+".js"), []byte(`WUWA_FLOORS("`+state+`",`+string(out)+");")); err != nil {
		return err
	}
	knownFloors()
	tell("", 0, true, "", true)
	return nil
}

// Where a floor picture is not see-through: 64 by 64 squares, one bit each. The page cannot read this from a file by itself.
func shapeOf(file string) string {
	f, err := os.Open(file)
	if err != nil {
		return ""
	}
	defer f.Close()
	p, err := png.Decode(f)
	if err != nil {
		note("  %s could not be read: %v", filepath.Base(file), err)
		return ""
	}
	b, bits := p.Bounds(), make([]byte, 512)
	for i := range 64 * 64 {
		for k := range 4 {
			x, y := b.Min.X+(4*(i%64)+1+2*(k%2))*b.Dx()/256, b.Min.Y+(4*(i/64)+1+2*(k/2))*b.Dy()/256
			if _, _, _, a := p.At(x, y).RGBA(); a > 0x4000 {
				bits[i/8] |= 1 << (i % 8)
				break
			}
		}
	}
	return base64.StdEncoding.EncodeToString(bits)
}

type floorType struct {
	ID    string   `json:"id"`
	Spots [][5]any `json:"spots"` // x and y in metres, area, floor, country.
}

// The markers that are on a floor. Those with floor -1000000 are the entrances on the surface.
func floorMarkers(position string) ([]floorType, error) {
	b, err := os.ReadFile(position)
	if err != nil {
		return nil, err
	}
	var all []struct {
		ID       string `json:"id"`
		Location []struct {
			X, Y    num
			Level   any `json:"level"`
			Country num `json:"countryId"`
		} `json:"location"`
	}
	if err = json.Unmarshal(b, &all); err != nil {
		return nil, err
	}
	out := []floorType{}
	for _, t := range all {
		o := floorType{ID: t.ID}
		for _, l := range t.Location {
			n, area, ok := strings.Cut(fmt.Sprint(l.Level), "/")
			if !ok || !l.X.ok || !l.Y.ok || n == "-1000000" {
				continue
			}
			o.Spots = append(o.Spots, [5]any{l.X.v / 100, l.Y.v / 100, area, n, int(l.Country.v)})
		}
		if len(o.Spots) > 0 {
			out = append(out, o)
		}
	}
	return out, nil
}
