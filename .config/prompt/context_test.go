package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestContextUsesEnvironmentAndEscapesLabels(t *testing.T) {
	for key, value := range map[string]string{"AWS_PROFILE": "account-production", "AWS_REGION": "ap-northeast-1", "DOCKER_CONTEXT": "default", "KUBE_CONTEXT": "stage-%F\n", "DOTFILES_PROMPT_STATUS": "127"} {
		t.Setenv(key, value)
	}
	out := renderContext(renderer{"zsh"}, false)
	for _, want := range []string{"\033[1;31m%}AWS:account-production ap-northeast-1", "\033[1;33m%}K8s:stage-%%F\\n", "exit 127"} {
		if !strings.Contains(out, want) {
			t.Fatalf("missing %q in %q", want, out)
		}
	}
	if strings.Contains(out, "Docker:") || strings.Contains(renderContext(renderer{"fish"}, true), "ap-northeast-1") {
		t.Fatal("default context or narrow region displayed")
	}
}

func TestLinkedWorkspace(t *testing.T) {
	root := t.TempDir()
	gitDir := filepath.Join(root, ".git")
	mkdir(t, gitDir)
	mkdir(t, filepath.Join(root, ".jj"))
	if err := os.WriteFile(filepath.Join(gitDir, "commondir"), []byte("../.."), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "jj"), []byte("#!/bin/sh\n[ \"$1\" = --ignore-working-copy ] && printf 'abcd1234 topic extra'"), 0700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", root)
	tree, id := workspaceInfo(newCommands(root), root, gitDir)
	if tree != filepath.Base(root) || id != "abcd1234 topic" {
		t.Fatalf("tree=%s change=%s", tree, id)
	}
}

func TestPromptOptions(t *testing.T) {
	f := newFixture(t)
	f.env = append(f.env, "DOTFILES_PROMPT_WIDTH=66", "DOTFILES_PROMPT_STATUS=42", "DOTFILES_PROMPT_LIGHT=1")
	out := f.collect("fish", f.repo)
	if !strings.Contains(out, "exit 42") || !strings.Contains(out, "main") || !strings.Contains(out, "[light]") {
		t.Fatal(out)
	}
}
