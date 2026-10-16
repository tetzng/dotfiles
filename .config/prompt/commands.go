package main

import (
	"io"
	"os"
	"os/exec"
	"syscall"
	"time"
)

const (
	commandTimeout = 500 * time.Millisecond
	totalTimeout   = 800 * time.Millisecond
	maxOutput      = 2 * 1024 * 1024
	scanTimeout    = 30 * time.Millisecond
)

type commands struct {
	path     string
	deadline time.Time
	env      []string
}

func newCommands(path string) *commands {
	return &commands{path: path, deadline: time.Now().Add(totalTimeout), env: append(os.Environ(),
		"GIT_OPTIONAL_LOCKS=0", "GIT_TERMINAL_PROMPT=0", "MISE_AUTO_INSTALL=false",
		"MISE_EXEC_AUTO_INSTALL=false", "RUSTUP_AUTO_INSTALL=0", "GOTOOLCHAIN=local")}
}

// Every command shares the collection deadline. Pipes, output size, the process
// group, and the leader's wait are owned here, including on successful exits.
func (c *commands) run(timeout time.Duration, args ...string) []byte {
	deadline := time.Now().Add(timeout)
	if c.deadline.Before(deadline) {
		deadline = c.deadline
	}
	if !time.Now().Before(deadline) {
		return nil
	}
	reader, writer, err := os.Pipe()
	if err != nil {
		return nil
	}
	cmd := exec.Command(args[0], args[1:]...)
	cmd.Dir, cmd.Env, cmd.Stdout = c.path, c.env, writer
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err = cmd.Start(); err != nil {
		reader.Close()
		writer.Close()
		return nil
	}
	writer.Close()
	type readResult struct {
		data []byte
		err  error
	}
	reads := make(chan readResult, 1)
	waits := make(chan error, 1)
	go func() { data, err := io.ReadAll(io.LimitReader(reader, maxOutput+1)); reads <- readResult{data, err} }()
	go func() { waits <- cmd.Wait() }()
	readDone, waitDone := false, false
	defer func() {
		// Kill descendants even when their parent already returned a version.
		_ = syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
		reader.Close()
		if !waitDone {
			<-waits
		}
		if !readDone {
			<-reads
		}
	}()
	timer := time.NewTimer(max(0, time.Until(deadline)))
	defer timer.Stop()
	var output []byte
	for !readDone || !waitDone {
		select {
		case result := <-reads:
			readDone = true
			if result.err != nil || len(result.data) > maxOutput {
				return nil
			}
			output = result.data
		case err := <-waits:
			waitDone = true
			if err != nil {
				return nil
			}
		case <-timer.C:
			return nil
		}
	}
	return output
}

func (c *commands) git(timeout time.Duration, args ...string) []byte {
	return c.run(timeout, append([]string{"git", "-c", "core.fsmonitor=false"}, args...)...)
}

func (c *commands) gitPath(flag string) string {
	raw := c.git(150*time.Millisecond, "rev-parse", "--path-format=absolute", flag)
	if len(raw) > 0 && raw[len(raw)-1] == '\n' {
		raw = raw[:len(raw)-1]
	}
	return string(raw)
}

func readSmall(path string) string {
	fd, err := syscall.Open(path, syscall.O_RDONLY|syscall.O_NONBLOCK|syscall.O_NOFOLLOW, 0)
	if err != nil {
		return ""
	}
	defer syscall.Close(fd)
	var info syscall.Stat_t
	if syscall.Fstat(fd, &info) != nil || info.Mode&syscall.S_IFMT != syscall.S_IFREG {
		return ""
	}
	buffer := make([]byte, 4096)
	n, err := syscall.Read(fd, buffer)
	if err != nil {
		return ""
	}
	return trimDecoded(buffer[:n])
}
