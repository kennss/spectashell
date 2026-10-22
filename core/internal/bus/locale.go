// locale.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: the environment a local shell starts from: the app's own, without what describes the
// app's process, and with a LANG, which an app started from the Finder lacks (Docs/DESIGN.md
// §5.1).
//
// Notes:
// - LANG is the first of the user's preferred languages that the Mac has a UTF-8 locale for: the
//   language with the user's region when that exists ("ko-KR" → ko_KR.UTF-8), else the language's
//   own country ("en-KR" → en_US.UTF-8, since the Mac has no en_KR), else en_US.UTF-8. The language
//   is what decides which messages programs print, so it outranks the region.
// - Dropped: variables that describe the app's process rather than the user's session — launchd's
//   XPC_*, the bundle id, Xcode's and the dynamic linker's when run from Xcode, and the app's own
//   SDTERM_* settings.

package bus

import (
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// localeDir holds the system's locales.
var localeDir = "/usr/share/locale"

// shellEnv is the environment local shells start from.
func shellEnv(environ []string, preferred []string) []string {
	var out []string
	hasLocale := false
	for _, kv := range environ {
		k, _, _ := strings.Cut(kv, "=")
		if dropped(k) {
			continue
		}
		if k == "LANG" || k == "LC_ALL" || k == "LC_CTYPE" {
			hasLocale = true
		}
		out = append(out, kv)
	}
	if !hasLocale {
		out = append(out, "LANG="+pickLocale(preferred))
	}
	return out
}

func dropped(key string) bool {
	for _, prefix := range []string{"XPC_", "DYLD_", "__XCODE", "OS_ACTIVITY_", "SDTERM_"} {
		if strings.HasPrefix(key, prefix) {
			return true
		}
	}
	switch key {
	case "__CFBundleIdentifier", "NSUnbufferedIO", "MallocNanoZone", "CA_DEBUG_TRANSACTIONS", "CA_ASSERT_MAIN_THREAD_TRANSACTIONS":
		return true
	}
	return false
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
