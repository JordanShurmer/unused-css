package main

// Glob-style matcher for keep patterns.
//
// Supported wildcards:
//   *   matches any (possibly empty) run of CSS class-ident chars
//       (letters, digits, '-', '_'). It does NOT cross to another class.
//   ?   matches exactly one class-ident char
//
// Everything else matches literally. Matching is case-sensitive because CSS
// class names are case-sensitive in HTML5.
//
// Examples:
//   "btn-*"      matches "btn-primary", "btn-", but NOT "mybtn-x"
//   "*-active"   matches "is-active", "nav-active"
//   "icon-*-lg"  matches "icon-home-lg"
//   "col-?"      matches "col-1", "col-a", but not "col-12"
//   "exact"      matches only "exact"

// class_is_kept reports whether `name` matches any of the configured keep
// patterns. An empty pattern list always returns false.
class_is_kept :: proc(name: string, patterns: []string) -> bool {
	for pat in patterns {
		if _glob_match(pat, name) { return true }
	}
	return false
}

// _glob_match does classic backtracking wildcard matching, restricted so that
// `*` only consumes characters that are valid in a CSS class identifier. This
// keeps patterns intentionally scoped to a single class — they cannot sprawl
// into unrelated text.
_glob_match :: proc(pattern, text: string) -> bool {
	pi, ti := 0, 0
	pn, tn := len(pattern), len(text)

	// Backtrack anchors: position of last '*' in pattern, and the text
	// position we'd resume matching from on mismatch.
	star_p := -1
	star_t := 0

	for ti < tn {
		if pi < pn && pattern[pi] == '*' {
			star_p = pi
			star_t = ti
			pi += 1
			continue
		}
		if pi < pn && (pattern[pi] == '?' || pattern[pi] == text[ti]) {
			// '?' matches only ident chars
			if pattern[pi] == '?' && !_keep_ident(text[ti]) {
				// fall through to backtrack
			} else {
				pi += 1
				ti += 1
				continue
			}
		}
		// Mismatch — can we backtrack to a previous '*'?
		if star_p >= 0 {
			// '*' only consumes ident chars; if current char isn't one,
			// the star cannot swallow it and we fail.
			if !_keep_ident(text[star_t]) { return false }
			star_t += 1
			ti = star_t
			pi = star_p + 1
			continue
		}
		return false
	}

	// Consume any trailing '*' in the pattern
	for pi < pn && pattern[pi] == '*' { pi += 1 }
	return pi == pn
}

_keep_ident :: proc(c: byte) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		(c >= '0' && c <= '9') || c == '-' || c == '_'
}