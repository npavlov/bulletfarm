package service

import (
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"strings"
)

// Render writes the unit file for spec: a launchd plist or a systemd unit.
func Render(l Layout, spec Spec) ([]byte, error) {
	if err := validate(l, spec); err != nil {
		return nil, err
	}
	switch l.Kind {
	case Launchd:
		return renderLaunchd(l, spec), nil
	case Systemd:
		return renderSystemd(l, spec), nil
	}
	return nil, cannotRun("unknown service manager %q", l.Kind)
}

func validate(l Layout, spec Spec) error {
	if spec.Program == "" {
		return errors.New("no program to run")
	}
	if len(spec.Env) == 0 || spec.Env[0].Name != "PATH" {
		return errors.New("the environment must start with PATH")
	}
	values := append(spec.Argv(), spec.WorkingDir, l.LogPath, l.Name)
	for _, e := range spec.Env {
		if e.Name == "" || strings.ContainsAny(e.Name, "= \t") {
			return fmt.Errorf("bad environment variable name %q", e.Name)
		}
		values = append(values, e.Name, e.Value)
	}
	for _, v := range values {
		if strings.ContainsAny(v, "\x00\r\n") {
			return fmt.Errorf("%q contains a line break or NUL, which a unit file cannot hold", v)
		}
	}
	return nil
}

const header = "Bullet Farm control center. Written by `bulletfarm-cc service install`;\n" +
	"run that again to change it, and `bulletfarm-cc service uninstall` to remove it."

// renderLaunchd writes a LaunchAgent. KeepAlive restarts the service when
// it exits with an error but not after a clean stop. AbandonProcessGroup
// keeps tmux servers and gc processes the control center started alive when
// it stops: they belong to the city, not to the control center.
func renderLaunchd(l Layout, spec Spec) []byte {
	var b strings.Builder
	b.WriteString(`<?xml version="1.0" encoding="UTF-8"?>` + "\n")
	b.WriteString(`<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">` + "\n")
	b.WriteString("<!--\n  " + strings.ReplaceAll(header, "\n", "\n  ") + "\n-->\n")
	b.WriteString("<plist version=\"1.0\">\n<dict>\n")
	key := func(k string) { b.WriteString("\t<key>" + xmlText(k) + "</key>\n") }
	str := func(indent, v string) { b.WriteString(indent + "<string>" + xmlText(v) + "</string>\n") }

	key("Label")
	str("\t", l.Name)
	key("ProgramArguments")
	b.WriteString("\t<array>\n")
	for _, a := range spec.Argv() {
		str("\t\t", a)
	}
	b.WriteString("\t</array>\n")
	if spec.WorkingDir != "" {
		key("WorkingDirectory")
		str("\t", spec.WorkingDir)
	}
	key("EnvironmentVariables")
	b.WriteString("\t<dict>\n")
	for _, e := range spec.Env {
		b.WriteString("\t\t<key>" + xmlText(e.Name) + "</key>\n")
		str("\t\t", e.Value)
	}
	b.WriteString("\t</dict>\n")
	key("RunAtLoad")
	b.WriteString("\t<true/>\n")
	key("KeepAlive")
	b.WriteString("\t<dict>\n\t\t<key>SuccessfulExit</key>\n\t\t<false/>\n\t</dict>\n")
	key("ThrottleInterval")
	b.WriteString("\t<integer>10</integer>\n")
	key("AbandonProcessGroup")
	b.WriteString("\t<true/>\n")
	key("StandardOutPath")
	str("\t", l.LogPath)
	key("StandardErrorPath")
	str("\t", l.LogPath)
	b.WriteString("</dict>\n</plist>\n")
	return []byte(b.String())
}

func xmlText(s string) string {
	var b strings.Builder
	_ = xml.EscapeText(&b, []byte(s))
	return b.String()
}

// renderSystemd writes a user unit. Restart=on-failure mirrors launchd's
// KeepAlive; KillMode=process stops only the control center itself, not
// the tmux servers and gc processes it started.
func renderSystemd(l Layout, spec Spec) []byte {
	var b strings.Builder
	b.WriteString("# " + strings.ReplaceAll(header, "\n", "\n# ") + "\n")
	b.WriteString("[Unit]\nDescription=Bullet Farm control center\n\n")
	b.WriteString("[Service]\nType=simple\n")
	quoted := make([]string, 0, len(spec.Args)+1)
	for _, a := range spec.Argv() {
		quoted = append(quoted, systemdArg(a))
	}
	b.WriteString("ExecStart=" + strings.Join(quoted, " ") + "\n")
	if spec.WorkingDir != "" {
		b.WriteString("WorkingDirectory=" + systemdSpecifiers(spec.WorkingDir) + "\n")
	}
	for _, e := range spec.Env {
		b.WriteString("Environment=" + systemdQuote(systemdSpecifiers(e.Name+"="+e.Value)) + "\n")
	}
	b.WriteString("Restart=on-failure\nRestartSec=10\nKillMode=process\n")
	b.WriteString("StandardOutput=append:" + systemdSpecifiers(l.LogPath) + "\n")
	b.WriteString("StandardError=append:" + systemdSpecifiers(l.LogPath) + "\n")
	b.WriteString("\n[Install]\nWantedBy=default.target\n")
	return []byte(b.String())
}

// systemdSpecifiers escapes % so systemd does not expand specifiers.
func systemdSpecifiers(s string) string { return strings.ReplaceAll(s, "%", "%%") }

// systemdArg writes one ExecStart argument: specifiers and $ variables are
// escaped, and the argument is quoted when it has spaces or quoting
// characters.
func systemdArg(s string) string {
	s = strings.ReplaceAll(systemdSpecifiers(s), "$", "$$")
	if s != "" && !strings.ContainsAny(s, " \t\"'\\;") {
		return s
	}
	return systemdQuote(s)
}

func systemdQuote(s string) string {
	s = strings.ReplaceAll(s, `\`, `\\`)
	s = strings.ReplaceAll(s, `"`, `\"`)
	return `"` + s + `"`
}

// ParseArgv reads the program and its arguments back from a unit file this
// package rendered.
func ParseArgv(kind Kind, data []byte) ([]string, error) {
	switch kind {
	case Launchd:
		return parsePlistArgv(data)
	case Systemd:
		return parseSystemdArgv(data)
	}
	return nil, fmt.Errorf("unknown service manager %q", kind)
}

func parsePlistArgv(data []byte) ([]string, error) {
	dec := xml.NewDecoder(strings.NewReader(string(data)))
	dec.Strict = false
	var lastKey string
	var inArgs bool
	var argv []string
	for {
		tok, err := dec.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, fmt.Errorf("reading plist: %w", err)
		}
		switch t := tok.(type) {
		case xml.StartElement:
			switch {
			case t.Name.Local == "key":
				var k string
				if err := dec.DecodeElement(&k, &t); err != nil {
					return nil, err
				}
				lastKey = k
			case t.Name.Local == "array" && lastKey == "ProgramArguments":
				inArgs = true
			case t.Name.Local == "string" && inArgs:
				var v string
				if err := dec.DecodeElement(&v, &t); err != nil {
					return nil, err
				}
				argv = append(argv, v)
			}
		case xml.EndElement:
			if t.Name.Local == "array" && inArgs {
				return argv, nil
			}
		}
	}
	return nil, errors.New("plist has no ProgramArguments")
}

func parseSystemdArgv(data []byte) ([]string, error) {
	for _, line := range strings.Split(string(data), "\n") {
		rest, ok := strings.CutPrefix(strings.TrimSpace(line), "ExecStart=")
		if !ok {
			continue
		}
		return splitSystemd(rest)
	}
	return nil, errors.New("unit has no ExecStart")
}

// splitSystemd undoes systemdArg for a whole ExecStart line.
func splitSystemd(s string) ([]string, error) {
	var argv []string
	var cur strings.Builder
	inWord, inQuote := false, false
	for i := 0; i < len(s); i++ {
		c := s[i]
		switch {
		case inQuote && c == '\\' && i+1 < len(s):
			i++
			cur.WriteByte(s[i])
		case c == '"':
			inQuote = !inQuote
			inWord = true
		case !inQuote && (c == ' ' || c == '\t'):
			if inWord {
				argv = append(argv, cur.String())
				cur.Reset()
				inWord = false
			}
		case (c == '%' || c == '$') && i+1 < len(s) && s[i+1] == c:
			i++
			cur.WriteByte(c)
			inWord = true
		default:
			cur.WriteByte(c)
			inWord = true
		}
	}
	if inQuote {
		return nil, errors.New("unterminated quote in ExecStart")
	}
	if inWord {
		argv = append(argv, cur.String())
	}
	return argv, nil
}
