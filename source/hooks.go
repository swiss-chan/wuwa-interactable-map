//go:build test

package main

import (
	"net/url"
	"os"
	"strings"
)

// Only in test builds: use a stand-in site in place of the real ones.
func init() {
	if s := os.Getenv("WUWA_TEST_SITE"); s != "" {
		base, kuroStatic, kuroAPI = s, s+"/kuro", s+"/kuro"
		photoHost = func(u *url.URL) bool { return strings.HasPrefix(u.String(), s) }
	}
	if s := os.Getenv("WUWA_TEST_ICONS"); s != "" {
		siteAPI, siteFiles = s+"/map", s+"/images/"
	}
	if s := os.Getenv("WUWA_TEST_UPDATE"); s != "" {
		updates = s
	}
}
