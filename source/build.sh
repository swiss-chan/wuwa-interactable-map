#!/bin/sh
# Builds "WuWa Map.exe" and version.txt into the folder given. Needs Go, and "npm i resedit" in tools/.
set -e
out=$1; tags=$2; cd "$(dirname "$0")"; v=$(sed -n 's/^const app = //p' main.go); grep -q "^const APP = $v;" page.html || { echo "page.html has another version"; exit 1; }
CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -tags "$tags" -trimpath -ldflags "-s -w -H windowsgui" -o /tmp/raw.exe .
node tools/finish.mjs /tmp/raw.exe "$out/WuWa Map.exe" icon.ico "$v"; echo "$v $(sha256sum "$out/WuWa Map.exe" | cut -d' ' -f1)" > "$out/version.txt"; cat "$out/version.txt"
