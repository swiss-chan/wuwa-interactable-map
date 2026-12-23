package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
)

// The map opens in the browser named in browser.txt, else in the usual browser of this computer.

type browser struct{ Name, Exe string }

var (
	browsers []browser // The ones on this computer.
	using    string    // The name of the one that is used.
)

// How to ask for a window of its own. Browsers built on Chromium can open a page without tabs and address bar.
func openWith(exe, link string) (args []string, own bool) {
	switch strings.TrimSuffix(strings.ToLower(filepath.Base(strings.ReplaceAll(exe, `\`, "/"))), ".exe") {
	case "brave", "chrome", "msedge", "chromium", "vivaldi", "thorium", "helium":
		return []string{"--start-maximized", "--app=" + link}, true
	case "opera", "launcher": // Opera
		return []string{"--new-window", link}, true
	case "firefox", "librewolf", "waterfox", "floorp", "zen", "palemoon":
		return []string{"-new-window", link}, true
	}
	return []string{link}, false
}

// In browser.txt this means: whichever browser Windows opens web links with.
const usualWord = "usual"

func choiceFile() string { return filepath.Join(home, "browser.txt") }

// The chosen browser, the usual one, or any other. Those who used the map before version 22 had Brave first, and their progress is there.
func pickBrowser(usual string, before bool) (order []browser) {
	want := ""
	if b, err := os.ReadFile(choiceFile()); err == nil {
		want = strings.TrimSpace(strings.TrimPrefix(string(b), "\ufeff"))
	} else {
		want = usualWord
		for _, b := range browsers {
			if before && b.Name == "Brave" {
				want = "Brave"
			}
		}
		put(choiceFile(), []byte(want+"\r\n"))
	}
	if strings.EqualFold(want, usualWord) {
		want = ""
	}
	var first, second, rest []browser
	for _, b := range browsers {
		switch {
		case want != "" && (strings.EqualFold(b.Name, want) || strings.EqualFold(b.Exe, want)):
			first = append(first, b)
		case strings.EqualFold(b.Exe, usual):
			second = append(second, b)
		default:
			rest = append(rest, b)
		}
	}
	if len(first) == 0 && want != "" { // "Firefox" is enough for "Mozilla Firefox".
		for i, b := range append(append([]browser{}, second...), rest...) {
			if strings.Contains(strings.ToLower(b.Name), strings.ToLower(want)) {
				if i < len(second) {
					second = append(second[:i:i], second[i+1:]...)
				} else {
					rest = append(rest[:i-len(second):i-len(second)], rest[i-len(second)+1:]...)
				}
				first = append(first, b)
				break
			}
		}
	}
	if len(second) == 0 && usual != "" && len(first) == 0 {
		second = []browser{{strings.TrimSuffix(filepath.Base(strings.ReplaceAll(usual, `\`, "/")), ".exe"), usual}}
	}
	return append(append(first, second...), rest...)
}

func browserNames() []string {
	out := []string{}
	for _, b := range browsers {
		out = append(out, b.Name)
	}
	return out
}

// The page asks for another browser, and sends along everything it keeps. The map then opens there and takes it over.
func changeBrowser(b []byte) bool {
	var q struct {
		To   string          `json:"to"`
		ID   int64           `json:"id"`
		Data json.RawMessage `json:"data"`
	}
	if json.Unmarshal(b, &q) != nil {
		return false
	}
	known := false
	for _, b := range browsers {
		known = known || b.Name == q.To
	}
	if !known || put(choiceFile(), []byte(q.To+"\r\n")) != nil {
		return false
	}
	if _, ok := readBackup(q.Data); ok {
		s, _ := json.Marshal(map[string]any{"id": q.ID, "from": using, "to": q.To, "data": q.Data})
		put(filepath.Join(data, "moved.js"), []byte("WUWA_MOVED("+string(s)+");"))
	}
	note("The map moves from %s to %s.", using, q.To)
	return true
}
