// locale.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-30
//
// Purpose: the environment a local shell starts from: the app's own, with a LANG, which an app
// started from the Finder lacks (Docs/design/02-CONNECTIONS.md §1). The engine keeps only its login
// session's variables of it (termhost.TerminalEnv), so nothing of the app's process, nor of
// whatever started the app, reaches the shell.
//
// Notes:
// - LANG is the first of the user's preferred languages that the Mac has a UTF-8 locale for: the
//   language with the user's region when that exists ("ko-KR" → ko_KR.UTF-8), else the language's
//   own country ("en-KR" → en_US.UTF-8, since the Mac has no en_KR), else en_US.UTF-8. The language
//   is what decides which messages programs print, so it outranks the region.

package bus

import (
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
)

// localeDir holds the system's locales.
var localeDir = "/usr/share/locale"

// shellEnv is the environment local shells start from.
func shellEnv(environ []string, preferred []string) []string {
	out := slices.Clip(environ)
	for _, kv := range environ {
		k, _, _ := strings.Cut(kv, "=")
		if k == "LANG" || k == "LC_ALL" || k == "LC_CTYPE" {
			return out
		}
	}
	return append(out, "LANG="+pickLocale(preferred))
}

// pickLocale returns the UTF-8 locale for the first preferred language the system has one for.
func pickLocale(preferred []string) string {
	for _, tag := range preferred {
		lang, region := splitTag(tag)
		if lang == "" {
			continue
		}
		if region != "" && hasLocale(lang+"_"+region+".UTF-8") {
			return lang + "_" + region + ".UTF-8"
		}
		if l := languageLocale(lang); l != "" {
			return l
		}
	}
	return "en_US.UTF-8"
}

// splitTag reads a BCP 47 tag's language and region: "en-KR" → en, KR; "zh-Hant-TW" → zh, TW.
func splitTag(tag string) (lang, region string) {
	parts := strings.FieldsFunc(tag, func(r rune) bool { return r == '-' || r == '_' })
	if len(parts) == 0 {
		return "", ""
	}
	lang = strings.ToLower(parts[0])
	for _, p := range parts[1:] {
		if len(p) == 2 {
			region = strings.ToUpper(p)
		}
	}
	return lang, region
}

// languageLocale returns a UTF-8 locale of lang: its own country's when there is one (de_DE,
// ja_JP; en_US for English), else the first by name.
func languageLocale(lang string) string {
	own := map[string]string{"en": "US", "ko": "KR", "ja": "JP", "zh": "CN", "sv": "SE", "da": "DK", "el": "GR",
		"cs": "CZ", "uk": "UA", "he": "IL", "hi": "IN", "ca": "ES", "sl": "SI", "et": "EE", "kk": "KZ", "hy": "AM",
		"eu": "ES", "be": "BY", "sr": "RS"}
	if region, ok := own[lang]; ok && hasLocale(lang+"_"+region+".UTF-8") {
		return lang + "_" + region + ".UTF-8"
	}
	if name := lang + "_" + strings.ToUpper(lang) + ".UTF-8"; hasLocale(name) {
		return name
	}
	matches, _ := filepath.Glob(filepath.Join(localeDir, lang+"_*.UTF-8"))
	sort.Strings(matches)
	if len(matches) > 0 {
		return filepath.Base(matches[0])
	}
	return ""
}

func hasLocale(name string) bool {
	fi, err := os.Stat(filepath.Join(localeDir, name))
	return err == nil && fi.IsDir()
}
