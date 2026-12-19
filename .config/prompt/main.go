package main

import (
	"flag"
	"fmt"
	"math"
	"os"
)

var diagnostics = flag.Bool("diagnose", false, "report collection times to stderr")

func main() {
	shell := flag.String("shell", "", "prompt shell: fish or zsh")
	path := flag.String("path", "", "current working directory")
	duration := flag.Float64("duration", 0, "previous command duration in milliseconds")
	jobs := flag.Int("jobs", 0, "background job count")
	flag.Parse()
	if (*shell != "fish" && *shell != "zsh") || *path == "" || flag.NArg() != 0 || math.IsNaN(*duration) || math.IsInf(*duration, 0) {
		fmt.Fprintln(os.Stderr, "usage: dotfiles-prompt --shell fish|zsh --path directory [--duration milliseconds] [--jobs count]")
		os.Exit(2)
	}
	fmt.Fprint(os.Stdout, prompt(*shell, *path, max(0, *duration), max(0, *jobs)))
}
