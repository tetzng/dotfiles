package main

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

func workspaceInfo(c *commands, root, gitDir string) (string, string) {
	var tree string
	if gitDir != "" && exists(filepath.Join(gitDir, "commondir")) {
		tree = filepath.Base(root)
	}
	if !directory(filepath.Join(root, ".jj")) {
		return tree, ""
	}
	template := `change_id.short(8) ++ if(local_bookmarks.len()==1, " " ++ local_bookmarks, if(!local_bookmarks && parents.len()==1, parents.map(|p| if(p.local_bookmarks().len()==1, " " ++ p.local_bookmarks())).join("")))`
	raw := c.run(commandTimeout, "jj", "--ignore-working-copy", "--no-integrate-operation", "log", "--no-graph", "-r", "@", "-T", template)
	fields := strings.Fields(trimDecoded(raw))
	return tree, strings.Join(fields[:min(2, len(fields))], " ")
}

func narrowTerminal() bool {
	columns, _ := strconv.Atoi(os.Getenv("DOTFILES_PROMPT_WIDTH"))
	return columns > 0 && columns < 90
}

var production = regexp.MustCompile(`(?i)(^|[./_:-])prod(uction)?($|[./_:-])`)
var staging = regexp.MustCompile(`(?i)(^|[./_:-])stag(e|ing)($|[./_:-])`)

func renderContext(r renderer, compact bool) string {
	profile := os.Getenv("AWS_PROFILE")
	if profile == "" {
		profile = os.Getenv("AWS_DEFAULT_PROFILE")
	}
	result := ""
	for _, item := range [][2]string{{"AWS", profile}, {"Docker", os.Getenv("DOCKER_CONTEXT")}, {"K8s", os.Getenv("KUBE_CONTEXT")}} {
		name, value := item[0], item[1]
		if value == "" || name == "Docker" && value == "default" {
			continue
		}
		color := "36"
		if production.MatchString(value) {
			color = "31"
		} else if staging.MatchString(value) {
			color = "33"
		}
		if name == "AWS" && !compact {
			region := os.Getenv("AWS_REGION")
			if region == "" {
				region = os.Getenv("AWS_DEFAULT_REGION")
			}
			if region != "" {
				value += " " + region
			}
		}
		result += r.color(color, name+":"+value) + " "
	}
	if code, err := strconv.Atoi(os.Getenv("DOTFILES_PROMPT_STATUS")); err == nil && code > 0 {
		result += r.color("31", "exit "+strconv.Itoa(code)) + " "
	}
	return result
}

func reportTime(section string, start time.Time) {
	if *diagnostics {
		fmt.Fprintf(os.Stderr, "%s %s\n", section, time.Since(start).Round(time.Microsecond))
	}
}
