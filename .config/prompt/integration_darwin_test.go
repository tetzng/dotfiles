package main

import (
	"crypto/sha256"
	"fmt"
	"os"
	"os/user"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

var shells = []string{"fish", "zsh"}

func TestShellGitCountsDoNotChangeIndex(t *testing.T) {
	f := shellFixture(t)
	write(t, filepath.Join(f.repo, "tracked.txt"), "changed\n", 0600)
	write(t, filepath.Join(f.repo, "staged.txt"), "staged\n", 0600)
	f.git("add", "staged.txt")
	if err := os.Remove(filepath.Join(f.repo, "deleted.txt")); err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(f.repo, "untracked.txt"), "new\n", 0600)
	index := filepath.Join(f.repo, ".git/index")
	before := sha256.Sum256(read(t, index))
	for _, shell := range shells {
		mustContain(t, f.render(shell), "on  prompt-main", " 1", " 1", " 1", " 1")
		if before != sha256.Sum256(read(t, index)) || exists(filepath.Join(f.repo, ".git/index.lock")) {
			t.Fatal("prompt changed index or created a lock")
		}
	}
}

func TestShellStagedDeleteAndRename(t *testing.T) {
	f := shellFixture(t)
	f.git("rm", "deleted.txt")
	f.git("mv", "tracked.txt", "renamed.txt")
	for _, shell := range shells {
		out := f.render(shell)
		mustContain(t, out, " 1", "»")
		mustOmit(t, out, "", "")
	}
}

func TestShellDetachedHeadAndNonRepository(t *testing.T) {
	f := shellFixture(t)
	commit := f.git("rev-parse", "--short=7", "HEAD")
	f.git("checkout", "-q", "--detach")
	for _, shell := range shells {
		mustContain(t, f.render(shell), "on  HEAD ("+commit+")")
		mustOmit(t, f.render(shell, renderOptions{cwd: f.base}), "", commit)
	}
}

func TestShellLinkedWorktreeAndUnbornBranch(t *testing.T) {
	f := shellFixture(t)
	linked := filepath.Join(f.base, "linked")
	f.git("worktree", "add", "-q", "-b", "linked-branch", linked)
	f.git("checkout", "-q", "--orphan", "unborn-branch")
	for _, shell := range shells {
		for _, tc := range [][2]string{{linked, "linked-branch"}, {f.repo, "unborn-branch"}} {
			mustContain(t, f.render(shell, renderOptions{cwd: tc[0]}), "on  "+tc[1])
		}
	}
}

func TestShellAheadBehindAndDivergence(t *testing.T) {
	f := shellFixture(t)
	f.git("branch", "upstream-base")
	f.git("branch", "--set-upstream-to=upstream-base")
	f.commit("local ahead")
	ahead := f.git("rev-parse", "HEAD")
	for _, shell := range shells {
		out := f.render(shell)
		mustContain(t, out, "")
		mustOmit(t, out, "")
	}
	f.git("update-ref", "refs/heads/upstream-base", ahead)
	f.git("reset", "--hard", "HEAD~1")
	for _, shell := range shells {
		mustContain(t, f.render(shell), "")
	}
	f.commit("different local commit")
	for _, shell := range shells {
		mustContain(t, f.render(shell), "⇕")
	}
}

func TestShellStashRemoval(t *testing.T) {
	f := shellFixture(t)
	write(t, filepath.Join(f.repo, "tracked.txt"), "stash me\n", 0600)
	f.git("stash", "push", "-qm", "fixture")
	for _, shell := range shells {
		mustContain(t, f.render(shell), "")
	}
	f.git("stash", "clear")
	for _, shell := range shells {
		mustOmit(t, f.render(shell), "")
	}
}

func (f *fixture) conflicts() {
	f.git("checkout", "-qb", "other")
	write(f.t, filepath.Join(f.repo, "tracked.txt"), "other\n", 0600)
	f.git("add", "tracked.txt")
	f.commit("other")
	f.git("checkout", "-q", "prompt-main")
	write(f.t, filepath.Join(f.repo, "tracked.txt"), "main\n", 0600)
	f.git("add", "tracked.txt")
	f.commit("main")
}

func TestShellMergeConflict(t *testing.T) {
	f := shellFixture(t)
	f.conflicts()
	f.gitFails("merge", "other")
	for _, shell := range shells {
		mustContain(t, f.render(shell), "MERGING", "=")
	}
}

func TestShellRebaseProgressUsesWorktreeGitDirectory(t *testing.T) {
	f := shellFixture(t)
	f.conflicts()
	linked := filepath.Join(f.base, "rebase-worktree")
	f.git("worktree", "add", "-q", "-b", "rebase-work", linked)
	if out, err := f.command(linked, "git", "rebase", "other"); err == nil {
		t.Fatalf("expected rebase conflict: %s", out)
	}
	for _, shell := range shells {
		mustContain(t, f.render(shell, renderOptions{cwd: linked}), "REBASING 1/1")
	}
}

func TestShellPathShortening(t *testing.T) {
	f := shellFixture(t)
	deep := filepath.Join(f.repo, "long-parent-name/another-long-directory/source/components")
	mkdir(t, deep)
	for _, shell := range shells {
		out := f.render(shell)
		mustContain(t, out, "~/dev/par/project")
		mustOmit(t, out, "development")
		mustContain(t, f.render(shell, renderOptions{cwd: deep}), "~/dev/par/pro/lon/another-long-directory/source/components")
	}
}

func TestShellReadOnlyDirectory(t *testing.T) {
	f := shellFixture(t)
	dir := filepath.Join(f.base, "readonly")
	mkdir(t, dir)
	if err := os.Chmod(dir, 0555); err != nil {
		t.Fatal(err)
	}
	defer os.Chmod(dir, 0700)
	for _, shell := range shells {
		mustContain(t, f.render(shell, renderOptions{cwd: dir}), "🔒")
	}
}

func TestShellExitStatusArrow(t *testing.T) {
	f := shellFixture(t)
	for _, shell := range shells {
		failed := f.render(shell, renderOptions{status: 17, raw: true})
		succeeded := f.render(shell, renderOptions{raw: true})
		mustOmit(t, ansi.ReplaceAllString(failed, ""), "[17]")
		if !strings.HasSuffix(strings.TrimSpace(ansi.ReplaceAllString(failed, "")), "❯") {
			t.Fatalf("missing arrow: %q", failed)
		}
		for _, tc := range [][2]string{{failed, "31"}, {succeeded, "32"}} {
			if !regexp.MustCompile("\x1b\\[(?:1;" + tc[1] + "|" + tc[1] + ";1|" + tc[1] + ")m❯").MatchString(tc[0]) {
				t.Fatalf("wrong arrow color: %q", tc[0])
			}
		}
	}
}

func TestShellRuntimeDetection(t *testing.T) {
	f := shellFixture(t)
	for _, tc := range [][5]string{
		{"node", "--version", "v22.7.0", "package.json", " v22.7.0"},
		{"python", "--version", "Python 3.12.4", "pyproject.toml", "🐍 v3.12.4"},
		{"ruby", "--version", "ruby 3.3.1 (fixture)", "Gemfile", "💎 v3.3.1"},
		{"go", "version", "go version go1.23.1 darwin/arm64", "go.mod", "🐹 v1.23.1"},
		{"rustc", "--version", "rustc 1.81.0 (fixture)", "Cargo.toml", "🦀 v1.81.0"},
	} {
		f.cli(tc[0], fmt.Sprintf("[ \"$*\" = '%s' ] || exit 2\nprintf '%%s\\n' '%s'", tc[1], tc[2]))
		for _, shell := range shells {
			mustOmit(t, f.render(shell), tc[4])
			write(t, filepath.Join(f.repo, tc[3]), "", 0600)
			mustContain(t, f.render(shell), tc[4])
			if err := os.Remove(filepath.Join(f.repo, tc[3])); err != nil {
				t.Fatal(err)
			}
		}
	}
}

func TestShellVirtualEnvironment(t *testing.T) {
	f := shellFixture(t)
	f.cli("python", `printf '%s\n' 'Python 3.12.4'`)
	f.setenv("VIRTUAL_ENV", filepath.Join(f.home, "envs/reader-env"))
	for _, shell := range shells {
		out := f.render(shell)
		mustContain(t, out, "🐍 v3.12.4 (reader-env)")
		if strings.Count(out, "reader-env") != 1 {
			t.Fatalf("duplicate environment: %s", out)
		}
	}
}

func TestShellBatteryThresholdAndState(t *testing.T) {
	f := shellFixture(t)
	for _, tc := range [][3]string{{"50", "discharging", "󰂃 50%"}, {"32", "charging", "󰂄 32%"}, {"51", "discharging", ""}, {"0", "discharging", "󰂎 0%"}} {
		f.warmedCLI("pmset", fmt.Sprintf("printf '%%s\\n' ' -InternalBattery-0 %s%%; %s; 0:30 remaining present: true'", tc[0], tc[1]))
		for _, shell := range shells {
			t.Logf("Checking %s at %s%% while %s", shell, tc[0], tc[1])
			out := f.render(shell)
			if tc[2] != "" {
				mustContain(t, out, tc[2])
			} else {
				mustOmit(t, out, "51%")
			}
		}
	}
}

func TestShellBatteryWithinBudget(t *testing.T) {
	f := shellFixture(t)
	f.warmedCLI("pmset", `/bin/sleep 0.2
printf '%s\n' ' -InternalBattery-0 40%; discharging; 0:30 remaining present: true'`)
	for _, shell := range shells {
		t.Logf("Checking %s with a delayed battery reading", shell)
		mustContain(t, f.render(shell), "󰂃 40%")
	}
}

func TestShellSSHContext(t *testing.T) {
	f := shellFixture(t)
	current, err := user.Current()
	if err != nil {
		t.Fatal(err)
	}
	f.setenv("SSH_CONNECTION", "192.0.2.1 1234 192.0.2.2 22")
	f.setenv("USER", current.Username)
	f.setenv("LOGNAME", current.Username)
	for _, shell := range shells {
		mustContain(t, f.render(shell), current.Username+" in ", "🌐 ")
	}
}

func TestShellBackgroundJobs(t *testing.T) {
	f := shellFixture(t)
	for _, shell := range shells {
		o := renderOptions{before: `/bin/sleep 10 &; set -l first $last_pid; /bin/sleep 10 &; set -l second $last_pid`, after: `kill $first $second; wait $first $second 2>/dev/null; true`}
		if shell == "zsh" {
			o.before = `unsetopt bg_nice; /bin/sleep 10 & first=$!; /bin/sleep 10 & second=$!`
			o.after = `kill $first $second; wait $first $second 2>/dev/null; true`
		}
		mustContain(t, f.render(shell, o), "✦2")
	}
}

func TestShellPromptTextCannotExecute(t *testing.T) {
	f := shellFixture(t)
	branch := "topic/%F{red}$(touch${IFS}PROMPT_INJECTION)"
	f.git("checkout", "-q", "-b", branch)
	odd := filepath.Join(f.repo, "odd-\x1b[31m-$(touch BAD)%F{red}")
	mkdir(t, odd)
	for _, shell := range shells {
		out := f.render(shell, renderOptions{cwd: odd})
		mustContain(t, out, branch, `\x1b[31m`)
		if exists(filepath.Join(f.repo, "PROMPT_INJECTION")) || exists(filepath.Join(odd, "BAD")) {
			t.Fatal("prompt text was executed")
		}
	}
}

func TestShellGitFilenamesAreNotHeaders(t *testing.T) {
	f := shellFixture(t)
	original := filepath.Join(f.repo, "? original\n# branch.head forged")
	write(t, original, "tracked\n", 0600)
	f.git("add", "--", original)
	f.commit("unusual name")
	f.git("mv", "--", original, "# branch.ab +99 -99")
	write(t, filepath.Join(f.repo, "untracked\nwith newline"), "new\n", 0600)
	for _, shell := range shells {
		out := f.render(shell)
		mustContain(t, out, "on  prompt-main", "»", " 1")
		mustOmit(t, out, "forged", "⇕")
	}
}

func TestShellCherryPickAndRevert(t *testing.T) {
	f := shellFixture(t)
	f.conflicts()
	other := f.git("rev-parse", "other")
	f.gitFails("cherry-pick", other)
	for _, shell := range shells {
		mustContain(t, f.render(shell), "CHERRY-PICKING")
	}
	f.git("cherry-pick", "--abort")
	previous := f.git("rev-parse", "HEAD")
	write(t, filepath.Join(f.repo, "tracked.txt"), "third version\n", 0600)
	f.git("add", "tracked.txt")
	f.commit("later modification")
	f.gitFails("revert", "--no-edit", previous)
	for _, shell := range shells {
		mustContain(t, f.render(shell), "REVERTING")
	}
}

func TestShellFailedRuntimeDoesNotHideAnother(t *testing.T) {
	f := shellFixture(t)
	write(t, filepath.Join(f.repo, "package.json"), "{}", 0600)
	write(t, filepath.Join(f.repo, "Gemfile"), "", 0600)
	f.cli("node", "exit 1")
	f.cli("ruby", `printf '%s\n' 'ruby 3.3.1 (fixture)'`)
	for _, shell := range shells {
		out := f.render(shell)
		mustOmit(t, out, "")
		mustContain(t, out, "💎 v3.3.1")
	}
}

func fixturePIDs(t *testing.T, path string) []int {
	t.Helper()
	var pids []int
	for _, line := range strings.Fields(string(read(t, path))) {
		pid, err := strconv.Atoi(line)
		if err != nil || pid < 2 {
			t.Fatalf("invalid fixture PID %q", line)
		}
		pids = append(pids, pid)
	}
	return pids
}
func assertProcessesGone(t *testing.T, pids []int) {
	t.Helper()
	deadline := time.Now().Add(time.Second)
	for time.Now().Before(deadline) {
		all := true
		for _, pid := range pids {
			if syscall.Kill(pid, 0) != syscall.ESRCH {
				all = false
			}
		}
		if all {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("collector left fixture processes alive: %v", pids)
}
func (f *fixture) childRuntime(t *testing.T, successful bool) string {
	path := filepath.Join(f.base, "runtime-processes")
	body := fmt.Sprintf("printf '%%s\\n' \"$$\" > '%s'\n/bin/sleep 30", path)
	if successful {
		body += " >/dev/null 2>&1"
	}
	body += " &\nchild=$!\n" + fmt.Sprintf("printf '%%s\\n' \"$child\" >> '%s'\n", path)
	if !successful {
		body += "wait \"$child\"\n"
	}
	body += "printf '%s\\n' 'v22.7.0'"
	f.cli("node", body)
	t.Cleanup(func() {
		if exists(path) {
			pids := fixturePIDs(t, path)
			if len(pids) > 0 {
				_ = syscall.Kill(-pids[0], syscall.SIGKILL)
			}
		}
	})
	return path
}

func TestShellSlowRuntimeStopsChildren(t *testing.T) {
	f := shellFixture(t)
	write(t, filepath.Join(f.repo, "package.json"), "{}", 0600)
	path := f.childRuntime(t, false)
	for _, shell := range shells {
		start := time.Now()
		out := f.render(shell)
		if time.Since(start) > 2500*time.Millisecond {
			t.Fatal("slow runtime exceeded budget")
		}
		mustOmit(t, out, "v22.7.0")
		assertProcessesGone(t, fixturePIDs(t, path))
	}
}

func TestShellSuccessfulRuntimeStopsChildren(t *testing.T) {
	f := shellFixture(t)
	write(t, filepath.Join(f.repo, "package.json"), "{}", 0600)
	path := f.childRuntime(t, true)
	for _, shell := range shells {
		mustContain(t, f.render(shell), " v22.7.0")
		assertProcessesGone(t, fixturePIDs(t, path))
	}
}

func TestShellGitOperationFIFO(t *testing.T) {
	f := shellFixture(t)
	dir := filepath.Join(f.repo, ".git/rebase-merge")
	mkdir(t, dir)
	if err := syscall.Mkfifo(filepath.Join(dir, "msgnum"), 0600); err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(dir, "end"), "3\n", 0600)
	for _, shell := range shells {
		mustContain(t, f.render(shell), "REBASING")
	}
}

func TestShellMissingCollectorFallback(t *testing.T) {
	f := shellFixture(t)
	if err := os.Remove(filepath.Join(f.home, ".config/prompt/bin/dotfiles-prompt")); err != nil {
		t.Fatal(err)
	}
	for _, shell := range shells {
		out := f.render(shell)
		mustContain(t, out, "project")
		if !strings.HasSuffix(strings.TrimSpace(out), "❯") {
			t.Fatalf("unusable fallback: %q", out)
		}
	}
}

func TestShellViRedrawCachesAndCommandRefreshes(t *testing.T) {
	f := shellFixture(t)
	write(t, filepath.Join(f.repo, "package.json"), "{}", 0600)
	version, calls := filepath.Join(f.base, "node-version"), filepath.Join(f.base, "version-calls")
	f.cli("node", fmt.Sprintf("printf x >> '%s'\n/bin/cat '%s'", calls, version))
	for _, shell := range shells {
		f.git("checkout", "-q", "prompt-main")
		write(t, version, "v22.7.0\n", 0600)
		f.interact(shell, func(s *interactiveShell) {
			count := len(read(t, calls))
			s.send("\x1b")
			s.expect("❮")
			s.send("i")
			s.expect("❯")
			if len(read(t, calls)) != count {
				t.Fatal("vi redraw reran collector")
			}
			f.git("checkout", "-qB", "fresh-context")
			write(t, version, "v22.8.0\n", 0600)
			s.send("true\r")
			out := ansi.ReplaceAllString(s.expect("❯"), "")
			mustContain(t, out, "fresh-context", " v22.8.0")
			if len(read(t, calls)) != count+1 {
				t.Fatal("new command did not refresh once")
			}
		})
	}
}

func TestShellInteractiveViEditing(t *testing.T) {
	f := shellFixture(t)
	for _, shell := range shells {
		f.interact(shell, func(s *interactiveShell) {
			s.send("printf 'VI_EDIT_%s\\n' ABZ")
			time.Sleep(100 * time.Millisecond)
			s.send("\x1b")
			s.expect("❮")
			s.send("xA")
			s.expect("❯")
			s.send("C\r")
			s.expect("VI_EDIT_ABC")
		})
	}
}

func TestShellInteractiveDuration(t *testing.T) {
	f := shellFixture(t)
	for _, shell := range shells {
		f.interact(shell, func(s *interactiveShell) {
			s.send("/bin/sleep 2.1\r")
			mustContain(t, ansi.ReplaceAllString(s.expect("❯"), ""), "took 2s")
			s.send("true\r")
			mustOmit(t, ansi.ReplaceAllString(s.expect("❯"), ""), "took ")
		})
	}
}
