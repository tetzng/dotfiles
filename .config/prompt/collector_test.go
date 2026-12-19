package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"fmt"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"syscall"
	"testing"
	"time"
)

var helperBinary, repositoryRoot string
var ansi = regexp.MustCompile("\\x1b\\[[0-?]*[ -/]*[@-~]|\\x1b\\][^\\x07\\x1b]*(?:\\x07|\\x1b\\\\)")

func TestMain(m *testing.M) {
	module, err := os.Getwd()
	if err != nil {
		panic(err)
	}
	repositoryRoot = filepath.Dir(filepath.Dir(module))
	build, err := os.MkdirTemp("", "dotfiles-prompt-build-")
	if err != nil {
		panic(err)
	}
	helperBinary = filepath.Join(build, "dotfiles-prompt")
	cmd := exec.Command("go", "build", "-buildvcs=false", "-trimpath", "-o", helperBinary, ".")
	cmd.Env = append(os.Environ(), "GOTOOLCHAIN=local", "GOPROXY=off", "GOSUMDB=off", "GOWORK=off", "CGO_ENABLED=0")
	if output, err := cmd.CombinedOutput(); err != nil {
		fmt.Fprintf(os.Stderr, "build prompt: %v\n%s", err, output)
		os.RemoveAll(build)
		os.Exit(1)
	}
	code := m.Run()
	os.RemoveAll(build)
	os.Exit(code)
}

type fixture struct {
	t                     *testing.T
	base, home, repo, bin string
	env                   []string
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	base, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	f := &fixture{t: t, base: base, home: filepath.Join(base, "home"), bin: filepath.Join(base, "bin")}
	f.repo = filepath.Join(f.home, "development", "parent-directory", "project")
	for _, dir := range []string{f.repo, f.bin, filepath.Join(f.home, ".cache/fish/generated_completions")} {
		mkdir(t, dir)
	}
	blocked := map[string]bool{}
	for _, name := range strings.Fields("SSH_CONNECTION SSH_CLIENT SSH_TTY VIRTUAL_ENV VIRTUAL_ENV_PROMPT CONDA_DEFAULT_ENV RUBY_VERSION RBENV_VERSION GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_COUNT STARSHIP_CONFIG") {
		blocked[name] = true
	}
	for _, entry := range os.Environ() {
		name, _, _ := strings.Cut(entry, "=")
		if !blocked[name] {
			f.env = append(f.env, entry)
		}
	}
	for name, value := range map[string]string{
		"HOME": f.home, "XDG_CONFIG_HOME": filepath.Join(f.home, ".config"),
		"XDG_DATA_HOME": filepath.Join(f.home, ".local/share"), "XDG_CACHE_HOME": filepath.Join(f.home, ".cache"),
		"ZDOTDIR": filepath.Join(f.home, ".config/zsh"), "TERM": "xterm-256color", "COLORTERM": "truecolor",
		"GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.DevNull, "GIT_OPTIONAL_LOCKS": "0",
		"GIT_EDITOR": "true", "GIT_SEQUENCE_EDITOR": "true", "GIT_TERMINAL_PROMPT": "0",
		"DOTFILES_PROMPT_TEST_BIN": f.bin,
	} {
		f.setenv(name, value)
	}
	f.setenv("PATH", f.bin+string(os.PathListSeparator)+os.Getenv("PATH"))
	f.git("init", "-q", "-b", "prompt-main")
	f.git("config", "user.name", "Prompt Test")
	f.git("config", "user.email", "prompt@example.invalid")
	f.git("config", "commit.gpgsign", "false")
	for _, name := range []string{"tracked.txt", "staged.txt", "deleted.txt"} {
		write(t, filepath.Join(f.repo, name), "before\n", 0600)
	}
	f.git("add", ".")
	f.commit("fixture")
	f.cli("pmset", `[ "$*" = '-g batt' ] || exit 2
printf '%s\n' 'Now drawing from AC Power' ' -InternalBattery-0 90%; charged; 0:00 remaining present: true'`)
	f.cli("starship", `touch "$HOME/starship-was-called"; exit 99`)
	return f
}

func mkdir(t *testing.T, path string) {
	t.Helper()
	if err := os.MkdirAll(path, 0700); err != nil {
		t.Fatal(err)
	}
}
func write(t *testing.T, path, text string, mode os.FileMode) {
	t.Helper()
	if err := os.WriteFile(path, []byte(text), mode); err != nil {
		t.Fatal(err)
	}
}
func read(t *testing.T, path string) []byte {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return b
}
func mustContain(t *testing.T, text string, values ...string) {
	t.Helper()
	for _, v := range values {
		if !strings.Contains(text, v) {
			t.Fatalf("missing %q in %q", v, text)
		}
	}
}
func mustOmit(t *testing.T, text string, values ...string) {
	t.Helper()
	for _, v := range values {
		if strings.Contains(text, v) {
			t.Fatalf("unexpected %q in %q", v, text)
		}
	}
}
func (f *fixture) setenv(name, value string) {
	for i, v := range f.env {
		if strings.HasPrefix(v, name+"=") {
			f.env[i] = name + "=" + value
			return
		}
	}
	f.env = append(f.env, name+"="+value)
}
func (f *fixture) cli(name, body string) {
	f.t.Helper()
	write(f.t, filepath.Join(f.bin, name), "#!/bin/sh\n"+body+"\n", 0700)
}

func (f *fixture) warmedCLI(name, body string) {
	f.t.Helper()
	f.cli(name, "[ \"$1\" = --warm-up ] && exit 0\n"+body)
	if _, err := f.command(f.repo, filepath.Join(f.bin, name), "--warm-up"); err != nil {
		f.t.Fatal(err)
	}
}

func (f *fixture) command(cwd string, args ...string) (string, error) {
	f.t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, args[0], args[1:]...)
	cmd.Dir = cwd
	cmd.Env = f.env
	out, err := cmd.CombinedOutput()
	return string(out), err
}
func (f *fixture) git(args ...string) string { f.t.Helper(); return f.gitAt(f.repo, args...) }
func (f *fixture) gitAt(cwd string, args ...string) string {
	f.t.Helper()
	out, err := f.command(cwd, append([]string{"git"}, args...)...)
	if err != nil {
		f.t.Fatalf("git %v: %v\n%s", args, err, out)
	}
	return strings.TrimSpace(out)
}
func (f *fixture) gitFails(args ...string) {
	f.t.Helper()
	if out, err := f.command(f.repo, append([]string{"git"}, args...)...); err == nil {
		f.t.Fatalf("git %v unexpectedly succeeded: %s", args, out)
	}
}
func (f *fixture) commit(message string) {
	f.t.Helper()
	f.git("commit", "-q", "--allow-empty", "-m", message)
}
func (f *fixture) collect(shell, path string, extra ...string) string {
	f.t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	args := append([]string{"--shell", shell, "--path", path}, extra...)
	cmd := exec.CommandContext(ctx, helperBinary, args...)
	cmd.Env = f.env
	cmd.Dir = path
	var errors bytes.Buffer
	cmd.Stderr = &errors
	out, err := cmd.Output()
	if err != nil || errors.Len() != 0 {
		f.t.Fatalf("collector: %v, stderr: %s", err, &errors)
	}
	return string(out)
}

// These assertions catch changed rendering, unsafe Git reads, and lost status records.
func TestCollectorGitCountsAndIndex(t *testing.T) {
	f := newFixture(t)
	write(t, filepath.Join(f.repo, "tracked.txt"), "changed\n", 0600)
	write(t, filepath.Join(f.repo, "staged.txt"), "staged\n", 0600)
	f.git("add", "staged.txt")
	if err := os.Remove(filepath.Join(f.repo, "deleted.txt")); err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(f.repo, "untracked.txt"), "new\n", 0600)
	index := filepath.Join(f.repo, ".git/index")
	before := sha256.Sum256(read(t, index))
	for _, shell := range []string{"fish", "zsh"} {
		out := ansi.ReplaceAllString(f.collect(shell, f.repo), "")
		mustContain(t, out, "~/dev/par/project", "on ", " prompt-main", " 1", " 1", " 1", " 1")
		if sha256.Sum256(read(t, index)) != before {
			t.Fatal("collector modified the Git index")
		}
		if _, err := os.Stat(filepath.Join(f.repo, ".git/index.lock")); !os.IsNotExist(err) {
			t.Fatal("collector created an index lock")
		}
	}
}

func TestCollectorDurationJobsAndEscaping(t *testing.T) {
	f := newFixture(t)
	path := filepath.Join(f.repo, "odd-\x1b[31m-%F{red}-\u202e")
	mkdir(t, path)
	for _, tc := range []struct{ duration, want string }{{"1999", ""}, {"2000", "2s"}, {"61000", "1m1s"}, {"90061000", "1d1h1m1s"}} {
		out := f.collect("fish", path, "--duration", tc.duration, "--jobs", "2")
		mustContain(t, out, `\x1b[31m`, `%F{red}`, `\u202e`, "✦2")
		if tc.want == "" {
			mustOmit(t, out, "took ")
		} else {
			mustContain(t, ansi.ReplaceAllString(out, ""), "took "+tc.want)
		}
	}
	mustContain(t, f.collect("zsh", path), "%%F{red}")
}

func TestCollectorTimeoutAndOutputLimit(t *testing.T) {
	f := newFixture(t)
	write(t, filepath.Join(f.repo, "package.json"), "{}", 0600)
	f.cli("node", "/bin/sleep 0.2; printf v22.7.0")
	mustContain(t, f.collect("fish", f.repo), "v22.7.0")
	for _, body := range []string{"/bin/sleep 5; printf v99.0.0", "printf v99.0.0; /usr/bin/yes x | /usr/bin/head -c 2097153"} {
		f.cli("node", body)
		start := time.Now()
		out := f.collect("fish", f.repo)
		if time.Since(start) > 1500*time.Millisecond {
			t.Fatal("command escaped its time budget")
		}
		mustOmit(t, out, "v99.0.0")
	}
}

func TestCollectorRuntimeEnvironmentPreventsInstalls(t *testing.T) {
	f := newFixture(t)
	write(t, filepath.Join(f.repo, "go.mod"), "", 0600)
	f.cli("go", `[ "$GOTOOLCHAIN:$MISE_AUTO_INSTALL:$MISE_EXEC_AUTO_INSTALL:$RUSTUP_AUTO_INSTALL:$GIT_OPTIONAL_LOCKS:$GIT_TERMINAL_PROMPT" = 'local:false:false:0:0:0' ] || exit 9
printf '%s\n' 'go version go1.23.1 darwin/arm64'`)
	mustContain(t, ansi.ReplaceAllString(f.collect("fish", f.repo), ""), "🐹 v1.23.1")
}

func TestCollectorGitMetadataCannotBlockOrFollowSymlinks(t *testing.T) {
	f := newFixture(t)
	dir := filepath.Join(f.repo, ".git/rebase-merge")
	mkdir(t, dir)
	if err := syscall.Mkfifo(filepath.Join(dir, "msgnum"), 0600); err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(dir, "end"), "3\n", 0600)
	start := time.Now()
	out := f.collect("fish", f.repo)
	mustContain(t, out, "REBASING")
	if time.Since(start) > 1800*time.Millisecond {
		t.Fatal("FIFO blocked collection")
	}
	if err := os.Remove(filepath.Join(dir, "msgnum")); err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(f.base, "step"), "2\n", 0600)
	if err := os.Symlink(filepath.Join(f.base, "step"), filepath.Join(dir, "msgnum")); err != nil {
		t.Fatal(err)
	}
	mustOmit(t, f.collect("fish", f.repo), "REBASING 2/3")
}

func TestCollectorFallbacksShareTheTotalBudget(t *testing.T) {
	f := newFixture(t)
	write(t, filepath.Join(f.repo, "pyproject.toml"), "", 0600)
	write(t, filepath.Join(f.repo, "package.json"), "{}", 0600)
	calls := filepath.Join(f.base, "python-calls")
	for _, name := range []string{"python", "python3", "python2"} {
		body := fmt.Sprintf("printf '%%s\\n' '%s' >> '%s'\n/bin/sleep 0.35\n", name, calls)
		if name == "python2" {
			body += "printf 'Python 2.7.99\\n'"
		} else {
			body += "exit 1"
		}
		f.warmedCLI(name, body)
	}
	f.warmedCLI("node", "printf v22.7.0")
	started := time.Now()
	out := f.collect("fish", f.repo)
	if time.Since(started) > 1500*time.Millisecond {
		t.Fatal("fallback commands escaped the shared budget")
	}
	mustContain(t, out, "v22.7.0")
	mustOmit(t, out, "2.7.99")
	// Process startup may consume the remaining budget before the last fallback.
	mustContain(t, string(read(t, calls)), "python\npython3\n")
}

func TestInvalidUTF8KeepsItsVisibleRepresentation(t *testing.T) {
	path := "/private/tmp/\xfffolder/deep/third/leaf"
	if got := safeText(shortenedPath(path, "/Users/unrelated", "")); got != `/pri/tmp/\udcfffo/deep/third/leaf` {
		t.Fatalf("invalid filename bytes disappeared during shortening: %q", got)
	}
	for _, tc := range []struct{ raw, want string }{
		{"\xff\xff", "��"}, {"\xe1\x80", "�"}, {"\xe1\x80x", "�x"},
		{"\xe0\x80\x80", "���"}, {"\xed\xa0\x80", "���"},
		{"\xf0\x90\x80x", "�x"}, {"\xf4\x90\x80\x80", "����"},
		{"日本語", "日本語"},
	} {
		if got := decoded([]byte(tc.raw)); got != tc.want {
			t.Errorf("decoded %x: got %q, want %q", tc.raw, got, tc.want)
		}
	}
}

func TestCollectorIncompleteGitAndDisabledFsmonitor(t *testing.T) {
	f := newFixture(t)
	marker := filepath.Join(f.base, "fsmonitor-called")
	hook := filepath.Join(f.base, "fsmonitor")
	write(t, hook, "#!/bin/sh\ntouch '"+marker+"'\nexit 1\n", 0700)
	f.git("config", "core.fsmonitor", hook)
	mustContain(t, f.collect("fish", f.repo), "prompt-main")
	if exists(marker) {
		t.Fatal("prompt ran a repository-provided fsmonitor hook")
	}
	// Return the fixed fixture's metadata directly. A shell -> Git exec wrapper
	// adds cold-start latency to the separate 150 ms root lookup being tested
	// elsewhere; this case isolates a timed-out status and its branch fallback.
	f.warmedCLI("git", `case "$*" in
  '-c core.fsmonitor=false rev-parse --path-format=absolute --show-toplevel') printf '%s\n' "$PWD" ;;
  '-c core.fsmonitor=false rev-parse --path-format=absolute --absolute-git-dir') printf '%s\n' "$PWD/.git" ;;
  '-c core.fsmonitor=false symbolic-ref --quiet --short HEAD') printf '%s\n' 'prompt-main' ;;
  '-c core.fsmonitor=false status --porcelain=v2 --branch --show-stash --ahead-behind --untracked-files=normal -z') /bin/sleep 2; exit 1 ;;
  *) exit 2 ;;
esac`)
	out := f.collect("fish", f.repo)
	mustContain(t, out, "prompt-main", "[Git ?]")
	mustOmit(t, out, "")
}

// Run the parallel collectors in the test process too, so go test -race covers
// their shared command state, rather than only the integration harness.
func TestConcurrentPromptCollectors(t *testing.T) {
	f := newFixture(t)
	for _, name := range strings.Fields("SSH_CONNECTION SSH_CLIENT SSH_TTY VIRTUAL_ENV VIRTUAL_ENV_PROMPT RUBY_VERSION RBENV_VERSION GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_COUNT") {
		t.Setenv(name, "")
		if err := os.Unsetenv(name); err != nil {
			t.Fatal(err)
		}
	}
	for _, entry := range f.env {
		name, value, _ := strings.Cut(entry, "=")
		t.Setenv(name, value)
	}
	for _, tc := range [][4]string{
		{"go", "go.mod", "go version go1.23.1 darwin/arm64", "🐹 v1.23.1"},
		{"node", "package.json", "v22.7.0", " v22.7.0"},
		{"python", "pyproject.toml", "Python 3.12.4", "🐍 v3.12.4"},
		{"ruby", "Gemfile", "ruby 3.3.1 (fixture)", "💎 v3.3.1"},
		{"rustc", "Cargo.toml", "rustc 1.81.0 (fixture)", "🦀 v1.81.0"},
	} {
		write(t, filepath.Join(f.repo, tc[1]), "", 0600)
		f.warmedCLI(tc[0], fmt.Sprintf("printf '%%s\\n' '%s'", tc[2]))
	}
	f.warmedCLI("pmset", "printf '%s\\n' ' -InternalBattery-0 40%; discharging; 0:30 remaining'")
	out := ansi.ReplaceAllString(prompt("fish", f.repo, 2100, 2), "")
	mustContain(t, out, "prompt-main", "🐹 v1.23.1", " v22.7.0", "🐍 v3.12.4", "💎 v3.3.1", "🦀 v1.81.0", "took 2s", "✦2")
	if runtime.GOOS == "darwin" {
		mustContain(t, out, "󰂃 40%")
	} else if strings.Contains(out, "40%") {
		t.Fatalf("unexpected battery output on %s: %q", runtime.GOOS, out)
	}
}

func TestCollectorHomeFallback(t *testing.T) {
	f := newFixture(t)
	current, err := user.Current()
	if err != nil {
		t.Fatal(err)
	}
	// No real commands are invoked while checking the user's home path.
	for _, name := range strings.Fields("git pmset go node python python3 python2 ruby rustc") {
		f.cli(name, "exit 1")
	}
	var env []string
	for _, entry := range f.env {
		if !strings.HasPrefix(entry, "HOME=") {
			env = append(env, entry)
		}
	}
	f.env = env
	mustContain(t, f.collect("fish", current.HomeDir), "\x1b[1;36m~\x1b[0m")
	// Python's expanduser treats an explicitly empty HOME as the root directory.
	f.setenv("HOME", "")
	mustContain(t, f.collect("fish", "/"), "\x1b[1;36m~\x1b[0m")
}
