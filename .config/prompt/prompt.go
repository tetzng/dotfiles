package main

import (
	"bytes"
	"fmt"
	"os"
	"os/user"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode"
	"unicode/utf8"
)

type gitInfo struct {
	tree, change                                              string
	light                                                     bool
	root, branch, commit, upstream, state                     string
	ahead, behind, stash                                      int
	conflicted, deleted, renamed, modified, staged, untracked int
	incomplete                                                bool
}

var divergencePattern = regexp.MustCompile(`^\+(\d+) -(\d+)$`)

// Replace malformed UTF-8 one maximal valid prefix at a time, matching the
// previous collector's decoding without combining adjacent invalid bytes.
func decoded(raw []byte) string {
	var result strings.Builder
	for len(raw) > 0 {
		r, size := utf8.DecodeRune(raw)
		if r == utf8.RuneError && size == 1 {
			length := 1
			switch {
			case raw[0] >= 0xc2 && raw[0] <= 0xdf:
				length = 2
			case raw[0] >= 0xe0 && raw[0] <= 0xef:
				length = 3
			case raw[0] >= 0xf0 && raw[0] <= 0xf4:
				length = 4
			}
			for size < length && size < len(raw) {
				low, high := byte(0x80), byte(0xbf)
				if size == 1 {
					switch raw[0] {
					case 0xe0:
						low = 0xa0
					case 0xed:
						high = 0x9f
					case 0xf0:
						low = 0x90
					case 0xf4:
						high = 0x8f
					}
				}
				if raw[size] < low || raw[size] > high {
					break
				}
				size++
			}
		}
		result.WriteRune(r)
		raw = raw[size:]
	}
	return result.String()
}
func trimDecoded(raw []byte) string { return strings.TrimSpace(decoded(raw)) }
func exists(path string) bool       { _, err := os.Stat(path); return err == nil }
func directory(path string) bool    { info, err := os.Stat(path); return err == nil && info.IsDir() }
func decimal(text string) bool {
	if text == "" {
		return false
	}
	for _, r := range text {
		if !unicode.Is(unicode.Nd, r) {
			return false
		}
	}
	return true
}

func parseGitStatus(raw []byte, info *gitInfo) {
	records := bytes.Split(raw, []byte{0})
	for i := 0; i < len(records); i++ {
		record := records[i]
		if bytes.HasPrefix(record, []byte("# ")) {
			key, value, _ := strings.Cut(decoded(record[2:]), " ")
			switch key {
			case "branch.head":
				info.branch = value
				if value == "(detached)" {
					info.branch = "HEAD"
				}
			case "branch.oid":
				if value != "(initial)" {
					info.commit = value[:min(7, len(value))]
				}
			case "branch.upstream":
				info.upstream = value
			case "branch.ab":
				if match := divergencePattern.FindStringSubmatch(value); match != nil {
					info.ahead, _ = strconv.Atoi(match[1])
					info.behind, _ = strconv.Atoi(match[2])
				}
			case "stash":
				info.stash, _ = strconv.Atoi(value)
			}
		} else if bytes.HasPrefix(record, []byte("? ")) {
			info.untracked++
		} else if bytes.HasPrefix(record, []byte("u ")) {
			info.conflicted++
		} else if bytes.HasPrefix(record, []byte("1 ")) || bytes.HasPrefix(record, []byte("2 ")) {
			fields := bytes.SplitN(record, []byte(" "), 4)
			if len(fields) < 3 || len(fields[1]) != 2 {
				continue
			}
			index, worktree := fields[1][0], fields[1][1]
			if index == 'D' || worktree == 'D' {
				info.deleted++
			}
			if index == 'R' || worktree == 'R' {
				info.renamed++
			}
			if strings.ContainsRune("AMTC", rune(index)) {
				info.staged++
			}
			dirtySubmodule := bytes.HasPrefix(fields[2], []byte("S")) && string(fields[2][1:]) != "..."
			if worktree == 'M' || dirtySubmodule {
				info.modified++
			}
			if record[0] == '2' {
				i++
			} // The original name is another NUL-delimited record.
		}
	}
}

func gitOperation(dir string) string {
	if dir == "" {
		return ""
	}
	for _, spec := range [][3]string{{"rebase-merge", "msgnum", "end"}, {"rebase-apply", "next", "last"}} {
		stateDir := filepath.Join(dir, spec[0])
		if !directory(stateDir) {
			continue
		}
		label := "REBASING"
		if spec[0] == "rebase-apply" && !exists(filepath.Join(stateDir, "rebasing")) {
			label = "AM/REBASE"
			if exists(filepath.Join(stateDir, "applying")) {
				label = "AM"
			}
		}
		step, count := readSmall(filepath.Join(stateDir, spec[1])), readSmall(filepath.Join(stateDir, spec[2]))
		if decimal(step) && decimal(count) {
			label += " " + step + "/" + count
		}
		return label
	}
	for _, spec := range [][2]string{{"MERGE_HEAD", "MERGING"}, {"REVERT_HEAD", "REVERTING"}, {"CHERRY_PICK_HEAD", "CHERRY-PICKING"}, {"BISECT_LOG", "BISECTING"}} {
		if exists(filepath.Join(dir, spec[0])) {
			return spec[1]
		}
	}
	todo := readSmall(filepath.Join(dir, "sequencer/todo"))
	if strings.HasPrefix(todo, "pick ") {
		return "CHERRY-PICKING"
	}
	if strings.HasPrefix(todo, "revert ") {
		return "REVERTING"
	}
	return ""
}

func collectGit(c *commands) gitInfo {
	info := gitInfo{root: c.gitPath("--show-toplevel")}
	if info.root == "" {
		return info
	}
	gitDir := c.gitPath("--absolute-git-dir")
	info.state = gitOperation(gitDir)
	info.tree, info.change = workspaceInfo(c, info.root, gitDir)
	if os.Getenv("DOTFILES_PROMPT_LIGHT") == "1" {
		info.light = true
		info.branch = trimDecoded(c.git(commandTimeout, "rev-parse", "--abbrev-ref", "HEAD"))
		return info
	}
	raw := c.git(commandTimeout, "status", "--porcelain=v2", "--branch", "--show-stash", "--ahead-behind", "--untracked-files=normal", "-z")
	if raw != nil {
		parseGitStatus(raw, &info)
		return info
	}
	info.incomplete = true
	info.branch = strings.TrimRight(decoded(c.git(100*time.Millisecond, "symbolic-ref", "--quiet", "--short", "HEAD")), "\n")
	return info
}

func realPath(path string) string {
	real, err := filepath.EvalSymlinks(path)
	if err != nil {
		return path
	}
	return real
}

func shortenedPath(path, home, root string) string {
	path, home = filepath.Clean(path), filepath.Clean(home)
	if path == home {
		return "~"
	}
	display := path
	if strings.HasPrefix(path, home+"/") {
		display = "~" + path[len(home):]
	}
	parts := strings.Split(display, "/")
	firstFull := max(0, len(parts)-3)
	if root != "" {
		rel, err := filepath.Rel(realPath(root), realPath(path))
		if err == nil && rel != ".." && !strings.HasPrefix(rel, "../") {
			descendants := 0
			if rel != "." {
				descendants = len(strings.Split(rel, "/"))
			}
			firstFull = max(firstFull, len(parts)-descendants-1)
		}
	}
	for i, part := range parts {
		if i < firstFull {
			end := 0
			for count := 0; count < 3 && end < len(part); count++ {
				_, size := utf8.DecodeRuneInString(part[end:])
				end += size
			}
			parts[i] = part[:end]
		}
	}
	result := strings.Join(parts, "/")
	if result == "" {
		return "/"
	}
	return result
}

func scanDirectory(path string) (map[string]bool, map[string]bool) {
	files, folders := map[string]bool{}, map[string]bool{}
	deadline := time.Now().Add(scanTimeout)
	dir, err := os.Open(path)
	if err != nil {
		return files, folders
	}
	defer dir.Close()
	for count := 0; count < 4096 && time.Now().Before(deadline); {
		entries, err := dir.ReadDir(64)
		for _, entry := range entries {
			if count >= 4096 || time.Now().After(deadline) {
				return files, folders
			}
			count++
			isDir := entry.IsDir()
			if entry.Type()&os.ModeSymlink != 0 {
				info, e := os.Stat(filepath.Join(path, entry.Name()))
				if e != nil && !os.IsNotExist(e) {
					continue
				}
				isDir = e == nil && info.IsDir()
			}
			if isDir {
				folders[entry.Name()] = true
			} else {
				files[entry.Name()] = true
			}
		}
		if err != nil {
			break
		}
	}
	return files, folders
}

type runtimeSpec struct {
	name                             string
	markers, extensions, directories []string
	choices                          [][]string
	pattern                          *regexp.Regexp
	symbol, color                    string
}

var runtimes = []runtimeSpec{
	{"go", []string{"go.mod", "go.sum", "go.work", "glide.yaml", "Gopkg.yml", "Gopkg.lock", ".go-version"}, []string{"go"}, []string{"Godeps"}, [][]string{{"go", "version"}}, regexp.MustCompile(`\bgo(\d+\.\d+(?:\.\d+)?[a-zA-Z0-9.+-]*)`), "🐹", "36"},
	{"node", []string{"package.json", ".node-version", ".nvmrc"}, []string{"js", "mjs", "cjs", "ts", "mts", "cts"}, []string{"node_modules"}, [][]string{{"node", "--version"}}, regexp.MustCompile(`\bv?(\d+\.\d+(?:\.\d+)?[a-zA-Z0-9.+-]*)`), "", "32"},
	{"python", []string{"requirements.txt", ".python-version", "pyproject.toml", "Pipfile", "tox.ini", "setup.py", "__init__.py"}, []string{"py", "ipynb"}, nil, [][]string{{"python", "--version"}, {"python3", "--version"}, {"python2", "--version"}}, regexp.MustCompile(`\bPython (\d+\.\d+(?:\.\d+)?[a-zA-Z0-9.+-]*)`), "🐍", "33"},
	{"ruby", []string{"Gemfile", ".ruby-version"}, []string{"rb"}, nil, [][]string{{"ruby", "--version"}}, regexp.MustCompile(`\bruby (\d+\.\d+(?:\.\d+)?[a-zA-Z0-9.+-]*)`), "💎", "31"},
	{"rust", []string{"Cargo.toml"}, []string{"rs"}, nil, [][]string{{"rustc", "--version"}}, regexp.MustCompile(`\brustc (\d+\.\d+(?:\.\d+)?[a-zA-Z0-9.+-]*)`), "🦀", "31"},
}

func runtimeEnabled(spec runtimeSpec, files, folders map[string]bool) bool {
	for _, marker := range spec.markers {
		if files[marker] {
			return true
		}
	}
	for _, dir := range spec.directories {
		if folders[dir] {
			return true
		}
	}
	for file := range files {
		if i := strings.LastIndexByte(file, '.'); i >= 0 {
			for _, ext := range spec.extensions {
				if file[i+1:] == ext {
					return true
				}
			}
		}
	}
	return spec.name == "python" && os.Getenv("VIRTUAL_ENV") != "" || spec.name == "ruby" && (os.Getenv("RUBY_VERSION") != "" || os.Getenv("RBENV_VERSION") != "")
}

type segment struct{ color, text string }

func collectRuntime(c *commands, spec runtimeSpec) segment {
	version := ""
	for _, choice := range spec.choices {
		if match := spec.pattern.FindSubmatch(c.run(commandTimeout, choice...)); match != nil {
			version = "v" + string(match[1])
			break
		}
	}
	environment := ""
	if spec.name == "python" && os.Getenv("VIRTUAL_ENV") != "" {
		environment = filepath.Base(strings.TrimRight(os.Getenv("VIRTUAL_ENV"), "/"))
		if environment == "." {
			environment = ""
		}
	}
	if version == "" && environment == "" {
		return segment{}
	}
	text := spec.symbol
	if version != "" {
		text += " " + version
	}
	if environment != "" {
		text += " (" + environment + ")"
	}
	return segment{spec.color, text}
}

var batteryPattern = regexp.MustCompile(`(\d+)%\s*;\s*([^;\n]+)`)

func collectBattery(c *commands) string {
	if runtime.GOOS != "darwin" {
		return ""
	}
	match := batteryPattern.FindSubmatch(c.run(commandTimeout, "pmset", "-g", "batt"))
	if match == nil {
		return ""
	}
	percentage, err := strconv.Atoi(string(match[1]))
	if err != nil || percentage > 50 {
		return ""
	}
	symbol := map[string]string{"charging": "󰂄", "discharging": "󰂃", "charged": "󰁹"}[strings.ToLower(trimDecoded(match[2]))]
	if symbol == "" {
		symbol = "󰁽"
	}
	if percentage == 0 {
		symbol = "󰂎"
	}
	return fmt.Sprintf("%s %d%%", symbol, percentage)
}

func durationText(milliseconds float64) string {
	if milliseconds < 2000 {
		return ""
	}
	seconds := int64(milliseconds / 1000)
	days := seconds / 86400
	seconds %= 86400
	hours := seconds / 3600
	seconds %= 3600
	minutes := seconds / 60
	seconds %= 60
	result := ""
	if days > 0 {
		result = fmt.Sprintf("%dd", days)
	}
	if hours > 0 || days > 0 {
		result += fmt.Sprintf("%dh", hours)
	}
	if minutes > 0 || hours > 0 || days > 0 {
		result += fmt.Sprintf("%dm", minutes)
	}
	return result + fmt.Sprintf("%ds", seconds)
}

func safeText(text string) string {
	var result strings.Builder
	for len(text) > 0 {
		r, size := utf8.DecodeRuneInString(text)
		if r == utf8.RuneError && size == 1 {
			fmt.Fprintf(&result, `\u%04x`, 0xdc00+int(text[0]))
			text = text[1:]
			continue
		}
		text = text[size:]
		switch r {
		case '\n':
			result.WriteString(`\n`)
		case '\r':
			result.WriteString(`\r`)
		case '\t':
			result.WriteString(`\t`)
		default:
			if r < 32 || r >= 127 && r < 160 {
				fmt.Fprintf(&result, `\x%02x`, r)
			} else if unicode.Is(unicode.Cf, r) || unicode.Is(unicode.Cs, r) {
				fmt.Fprintf(&result, `\u%04x`, r)
			} else {
				result.WriteRune(r)
			}
		}
	}
	return result.String()
}

type renderer struct{ shell string }

func (r renderer) literal(text string) string {
	text = safeText(text)
	if r.shell == "zsh" {
		text = strings.ReplaceAll(text, "%", "%%")
	}
	return text
}
func (r renderer) escape(code string) string {
	s := "\x1b[" + code + "m"
	if r.shell == "zsh" {
		return "%{" + s + "%}"
	}
	return s
}
func (r renderer) color(color, text string) string {
	return r.escape("1;"+color) + r.literal(text) + r.escape("0")
}

func renderGit(r renderer, info gitInfo) string {
	if info.root == "" {
		return ""
	}
	result := ""
	if info.branch != "" && !(info.branch == "HEAD" && info.change != "") {
		branch := info.branch
		upstream := info.upstream
		if _, rest, ok := strings.Cut(upstream, "/"); ok {
			upstream = rest
		}
		if info.upstream != "" && upstream != branch {
			branch += ":" + upstream
		}
		result += "on " + r.color("35", " "+branch) + " "
		if info.branch == "HEAD" && info.commit != "" {
			result += r.color("32", "("+info.commit+")") + " "
		}
	}
	if info.change != "" {
		result += r.color("35", "jj "+info.change) + " "
	}
	if info.tree != "" {
		result += r.color("36", "wt:"+info.tree) + " "
	}
	if info.light {
		result += r.color("33", "[light]") + " "
	}
	if info.state != "" {
		result += r.color("33", "("+info.state+")") + " "
	}
	if info.incomplete {
		return result + r.color("31", "[Git ?]") + " "
	}
	if info.conflicted > 0 {
		result += r.color("31", "=")
	}
	if info.stash > 0 {
		result += r.color("36", " ") + " "
	}
	for _, item := range []struct {
		count         int
		symbol, color string
		counted       bool
	}{
		{info.deleted, "", "31", true}, {info.renamed, "»", "31", false}, {info.modified, "", "34", true}, {info.staged, "", "32", true}, {info.untracked, "", "33", true},
	} {
		if item.count > 0 {
			text := item.symbol
			if item.counted {
				text += " " + strconv.Itoa(item.count)
			}
			result += r.color(item.color, text)
			if item.counted {
				result += " "
			}
		}
	}
	if info.ahead > 0 && info.behind > 0 {
		result += r.color("31", "⇕") + " "
	} else if info.ahead > 0 {
		result += r.color("35", " ") + " "
	} else if info.behind > 0 {
		result += r.color("35", " ") + " "
	}
	return result
}

func prompt(shell, path string, duration float64, jobs int) string {
	defer reportTime("total", time.Now())
	c := newCommands(path)
	r := renderer{shell}
	compact := narrowTerminal()
	var files, folders map[string]bool
	detect := !compact && os.Getenv("DOTFILES_PROMPT_LIGHT") != "1"
	if detect {
		files, folders = scanDirectory(path)
	}
	var info gitInfo
	var battery string
	versions := make([]segment, len(runtimes))
	var group sync.WaitGroup
	group.Add(2)
	go func() { defer group.Done(); defer reportTime("repository", time.Now()); info = collectGit(c) }()
	go func() { defer group.Done(); battery = collectBattery(c) }()
	for i, spec := range runtimes {
		if detect && runtimeEnabled(spec, files, folders) {
			group.Add(1)
			go func(i int, spec runtimeSpec) {
				defer group.Done()
				defer reportTime(spec.name, time.Now())
				versions[i] = collectRuntime(c, spec)
			}(i, spec)
		}
	}
	group.Wait()
	username := os.Getenv("USER")
	if username == "" {
		if current, err := user.Current(); err == nil {
			username = current.Username
		}
	}
	ssh := os.Getenv("SSH_CONNECTION") != "" || os.Getenv("SSH_CLIENT") != "" || os.Getenv("SSH_TTY") != ""
	logname, present := os.LookupEnv("LOGNAME")
	result := ""
	if ssh || os.Geteuid() == 0 || present && username != logname {
		color := "33"
		if os.Geteuid() == 0 {
			color = "31"
		}
		result += r.color(color, username) + " in "
	}
	if ssh {
		host, _ := os.Hostname()
		host, _, _ = strings.Cut(host, ".")
		result += r.color("32", "🌐 "+host) + " in "
	}
	home, homeSet := os.LookupEnv("HOME")
	if !homeSet {
		if current, err := user.Current(); err == nil {
			home = current.HomeDir
		}
	} else if home == "" {
		home = "/"
	}
	displayPath := shortenedPath(path, home, info.root)
	if compact && path != home {
		displayPath = filepath.Base(path)
	}
	result += r.color("36", displayPath)
	if syscall.Access(path, 2) != nil {
		result += r.color("31", "🔒")
	}
	result += " " + renderGit(r, info) + renderContext(r, compact)
	for _, version := range versions {
		if version.text != "" {
			result += "via " + r.color(version.color, version.text) + " "
		}
	}
	if text := durationText(duration); text != "" {
		result += "took " + r.color("33", text) + " "
	}
	result += "\n"
	if jobs > 0 {
		text := "✦"
		if jobs > 1 {
			text += strconv.Itoa(jobs)
		}
		result += r.color("34", text) + " "
	}
	if battery != "" {
		result += r.color("31", battery) + " "
	}
	return result + r.escape("0") // Keep line two through shell command substitution.
}
