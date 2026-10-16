package main

import (
	"bytes"
	"context"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
	"unsafe"
)

// A real terminal exercises fish's repainting and zsh's ZLE without Python or
// a PTY dependency. The ioctl constants come from the macOS SDK via syscall.
func openTerminal(t *testing.T) (*os.File, *os.File) {
	t.Helper()
	master, err := os.OpenFile("/dev/ptmx", os.O_RDWR, 0)
	if err != nil {
		t.Fatal(err)
	}
	ioctl := func(request uintptr, arg unsafe.Pointer) {
		_, _, errno := syscall.Syscall(syscall.SYS_IOCTL, master.Fd(), request, uintptr(arg))
		if errno != 0 {
			master.Close()
			t.Fatalf("PTY ioctl: %v", errno)
		}
	}
	ioctl(syscall.TIOCPTYGRANT, nil)
	ioctl(syscall.TIOCPTYUNLK, nil)
	var name [128]byte
	ioctl(syscall.TIOCPTYGNAME, unsafe.Pointer(&name[0]))
	end := bytes.IndexByte(name[:], 0)
	if end < 0 {
		master.Close()
		t.Fatal("invalid PTY name")
	}
	slave, err := os.OpenFile(string(name[:end]), os.O_RDWR, 0)
	if err != nil {
		master.Close()
		t.Fatal(err)
	}
	size := [4]uint16{40, 120, 0, 0}
	ioctl(syscall.TIOCSWINSZ, unsafe.Pointer(&size[0]))
	return master, slave
}

func copyTree(t *testing.T, source, target string) {
	t.Helper()
	err := filepath.WalkDir(source, func(path string, entry fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		if entry.Name() == "__pycache__" {
			return filepath.SkipDir
		}
		rel, err := filepath.Rel(source, path)
		if err != nil {
			return err
		}
		dest := filepath.Join(target, rel)
		if entry.IsDir() {
			return os.MkdirAll(dest, 0700)
		}
		if entry.Type()&os.ModeSymlink != 0 {
			link, err := os.Readlink(path)
			if err != nil {
				return err
			}
			return os.Symlink(link, dest)
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		return os.WriteFile(dest, data, 0600)
	})
	if err != nil {
		t.Fatal(err)
	}
}

func shellFixture(t *testing.T) *fixture {
	t.Helper()
	f := newFixture(t)
	for _, shell := range []string{"fish", "zsh"} {
		copyTree(t, filepath.Join(repositoryRoot, ".config", shell), filepath.Join(f.home, ".config", shell))
	}
	dest := filepath.Join(f.home, ".config/prompt/bin")
	mkdir(t, dest)
	write(t, filepath.Join(dest, "dotfiles-prompt"), string(read(t, helperBinary)), 0700)
	return f
}

type renderOptions struct {
	cwd, before, after string
	status             int
	raw                bool
}

func (f *fixture) render(shell string, options ...renderOptions) string {
	f.t.Helper()
	var o renderOptions
	if len(options) > 0 {
		o = options[0]
	}
	if o.cwd == "" {
		o.cwd = f.repo
	}
	var args []string
	if shell == "fish" {
		command := fmt.Sprintf(`set -p fish_function_path "$HOME/.config/fish/functions"
source "$HOME/.config/fish/config.fish"
__fish_config_interactive
set -gx PATH "$DOTFILES_PROMPT_TEST_BIN" $PATH
%s
fish_mode_prompt
sh -c 'exit %d'
fish_prompt
%s`, o.before, o.status, o.after)
		args = []string{"fish", "--no-config", "--interactive", "--command", command}
	} else {
		command := fmt.Sprintf(`source "$ZDOTDIR/.zshrc"
export PATH="$DOTFILES_PROMPT_TEST_BIN:$PATH"
%s
sh -c 'exit %d'
for prompt_hook in $precmd_functions; do "$prompt_hook"; done
print -Pr -- "$PROMPT"
%s`, o.before, o.status, o.after)
		args = []string{"zsh", "-dfi", "-c", command}
	}
	master, slave := openTerminal(f.t)
	defer master.Close()
	defer slave.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, args[0], args[1:]...)
	cmd.Dir = o.cwd
	cmd.Env = f.env
	cmd.Stdin = slave
	var errors bytes.Buffer
	cmd.Stderr = &errors
	out, err := cmd.Output()
	if err != nil || errors.Len() != 0 {
		f.t.Fatalf("%s: %v, stderr: %s", shell, err, &errors)
	}
	if exists(filepath.Join(f.home, "starship-was-called")) {
		f.t.Fatal("obsolete prompt was invoked")
	}
	if o.raw {
		return string(out)
	}
	return ansi.ReplaceAllString(string(out), "")
}

type interactiveShell struct {
	t        *testing.T
	terminal *os.File
	chunks   <-chan []byte
}

func (s *interactiveShell) send(keys string) {
	s.t.Helper()
	if _, err := s.terminal.Write([]byte(keys)); err != nil {
		s.t.Fatal(err)
	}
}
func (s *interactiveShell) expect(text string) string {
	s.t.Helper()
	timer := time.NewTimer(6 * time.Second)
	defer timer.Stop()
	var output strings.Builder
	for {
		select {
		case chunk, open := <-s.chunks:
			if !open {
				s.t.Fatalf("terminal closed while expecting %q: %q", text, output.String())
			}
			output.Write(chunk)
			if bytes.Contains(chunk, []byte("\x1b[0c")) {
				s.send("\x1b[?1;2c")
			}
			if strings.Contains(ansi.ReplaceAllString(output.String(), ""), text) {
				return output.String()
			}
		case <-timer.C:
			s.t.Fatalf("expected %q in terminal: %q", text, output.String())
		}
	}
}

func (f *fixture) interact(shell string, exercise func(*interactiveShell)) {
	f.t.Helper()
	var args []string
	if shell == "fish" {
		init := `set -p fish_function_path "$HOME/.config/fish/functions"; source "$HOME/.config/fish/config.fish"; set -gx PATH "$DOTFILES_PROMPT_TEST_BIN" $PATH; __fish_config_interactive`
		args = []string{"fish", "--no-config", "--interactive", "--init-command", init}
	} else {
		path := filepath.Join(f.home, ".config/zsh/.zshrc")
		write(f.t, path, string(read(f.t, path))+"\nexport PATH=\"$DOTFILES_PROMPT_TEST_BIN:$PATH\"\n", 0600)
		args = []string{"zsh", "-di"}
	}
	master, slave := openTerminal(f.t)
	cmd := exec.Command(args[0], args[1:]...)
	cmd.Dir = f.repo
	cmd.Env = f.env
	cmd.Stdin, cmd.Stdout, cmd.Stderr = slave, slave, slave
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true, Setctty: true, Ctty: 0}
	if err := cmd.Start(); err != nil {
		master.Close()
		slave.Close()
		f.t.Fatal(err)
	}
	slave.Close()
	chunks := make(chan []byte, 32)
	done := make(chan struct{})
	go func() {
		defer close(chunks)
		for {
			buffer := make([]byte, 65536)
			n, err := master.Read(buffer)
			if n > 0 {
				select {
				case chunks <- buffer[:n]:
				case <-done:
					return
				}
			}
			if err != nil {
				return
			}
		}
	}()
	defer func() {
		close(done)
		_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGTERM)
		master.Close()
		wait := make(chan error, 1)
		go func() { wait <- cmd.Wait() }()
		select {
		case <-wait:
		case <-time.After(time.Second):
			_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
			<-wait
		}
	}()
	s := &interactiveShell{f.t, master, chunks}
	s.expect("❯")
	exercise(s)
}
