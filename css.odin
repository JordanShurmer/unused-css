package main

import "core:os"
import "core:strings"

// ─── parser state ───────────────────────────────────────────────────────────

Css_Parser :: struct {
	data:  []byte,
	file:  string,
	pos:   int,
	line:  int, // 1-based
	col:   int, // 1-based
	lines: []int, // lines[i] = byte-offset of line i+1 start
}

_css_new :: proc(data: []byte, file: string) -> Css_Parser {
	t := make([dynamic]int)
	append(&t, 0)
	for i in 0 ..< len(data) {
		if data[i] == '\n' { append(&t, i + 1) }
	}
	return Css_Parser{data = data, file = file, pos = 0, line = 1, col = 1, lines = t[:]}
}

_css_destroy :: proc(p: ^Css_Parser) {
	// lines slice was backed by dynamic array; delete the backing memory
	// We need to free it — simplest: just leave for OS on exit
}

_css_lc :: proc(p: ^Css_Parser, offset: int) -> (line, col: int) {
	lines := p.lines
	lo, hi := 0, len(lines) - 1
	for lo < hi {
		mid := (lo + hi + 1) / 2
		if lines[mid] <= offset { lo = mid } else { hi = mid - 1 }
	}
	return lo + 1, offset - lines[lo] + 1
}

_css_adv :: proc(p: ^Css_Parser) {
	if p.pos >= len(p.data) { return }
	if p.data[p.pos] == '\n' { p.line += 1; p.col = 0 }
	p.col += 1
	p.pos += 1
}

_css_peek :: proc(p: ^Css_Parser, off: int = 0) -> byte {
	idx := p.pos + off
	if idx < len(p.data) { return p.data[idx] }
	return 0
}

// ─── comment / string skippers ───────────────────────────────────────────────

_css_skip_block_comment :: proc(p: ^Css_Parser) {
	// called after consuming /*
	for p.pos + 1 < len(p.data) {
		if p.data[p.pos] == '*' && p.data[p.pos + 1] == '/' { p.pos += 2; p.col += 2; return }
		_css_adv(p)
	}
	p.pos = len(p.data)
}

_css_skip_line_comment :: proc(p: ^Css_Parser) {
	for p.pos < len(p.data) && p.data[p.pos] != '\n' { p.pos += 1; p.col += 1 }
}

_css_skip_string :: proc(p: ^Css_Parser, quote: byte) {
	// called after opening quote was consumed
	for p.pos < len(p.data) {
		c := p.data[p.pos]
		if c == '\\' { _css_adv(p); if p.pos < len(p.data) { _css_adv(p) }; continue }
		if c == quote { _css_adv(p); return }
		_css_adv(p)
	}
}

_css_skip_ws :: proc(p: ^Css_Parser) {
	for p.pos < len(p.data) {
		c := p.data[p.pos]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' { _css_adv(p); continue }
		if c == '/' && _css_peek(p, 1) == '*' { p.pos += 2; p.col += 2; _css_skip_block_comment(p); continue }
		if c == '/' && _css_peek(p, 1) == '/' { p.pos += 2; p.col += 2; _css_skip_line_comment(p); continue }
		break
	}
}

// Skip { ... } block. p.pos must be AT {. Advances past }.
_css_skip_block :: proc(p: ^Css_Parser) {
	if p.pos < len(p.data) && p.data[p.pos] == '{' { _css_adv(p) }
	depth := 1
	for p.pos < len(p.data) && depth > 0 {
		c := p.data[p.pos]
		if c == '/' && _css_peek(p, 1) == '*' { p.pos += 2; p.col += 2; _css_skip_block_comment(p) }
		else if c == '/' && _css_peek(p, 1) == '/' { p.pos += 2; p.col += 2; _css_skip_line_comment(p) }
		else if c == '"' || c == '\'' { _css_adv(p); _css_skip_string(p, c) }
		else if c == '{' { depth += 1; _css_adv(p) }
		else if c == '}' { depth -= 1; _css_adv(p) }
		else { _css_adv(p) }
	}
}

// ─── selector collection ──────────────────────────────────────────────────

// Read up to { ; } skipping comments, respecting paren/bracket depth.
// Returns (sel_text, sel_start, sel_end, has_danger).
// p.pos ends AT the { or ; or }.
_css_collect_selector :: proc(p: ^Css_Parser) -> (text: string, sel_start, sel_end: int, has_danger: bool) {
	_css_skip_ws(p)
	sel_start = p.pos
	pd, bd := 0, 0 // paren depth, bracket depth

	for p.pos < len(p.data) {
		c := p.data[p.pos]

		if c == '/' && _css_peek(p, 1) == '*' { p.pos += 2; p.col += 2; _css_skip_block_comment(p); continue }
		if c == '/' && _css_peek(p, 1) == '/' { p.pos += 2; p.col += 2; _css_skip_line_comment(p); continue }

		if (c == '"' || c == '\'') && (pd > 0 || bd > 0) {
			_css_adv(p); _css_skip_string(p, c); continue
		}

		if c == '(' { pd += 1; _css_adv(p); continue }
		if c == ')' && pd > 0 { pd -= 1; _css_adv(p); continue }
		if c == '[' { bd += 1; _css_adv(p); continue }
		if c == ']' && bd > 0 { bd -= 1; _css_adv(p); continue }

		if c == '&' { has_danger = true }
		if c == '#' && _css_peek(p, 1) == '{' { has_danger = true }
		if c == '@' && _css_peek(p, 1) == '{' { has_danger = true }

		if pd == 0 && bd == 0 && (c == '{' || c == ';' || c == '}') { break }

		_css_adv(p)
	}

	sel_end = p.pos
	for sel_end > sel_start && _css_ws(p.data[sel_end - 1]) { sel_end -= 1 }
	text = string(p.data[sel_start:sel_end])

	if strings.contains(text, "@include") || strings.contains(text, "@mixin") ||
	   strings.contains(text, "@extend")  || strings.contains(text, ".mixin(") {
		has_danger = true
	}
	return
}

_css_ws :: proc(c: byte) -> bool {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

// ─── ident helpers ────────────────────────────────────────────────────────

_css_ident :: proc(c: byte) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
		(c >= '0' && c <= '9') || c == '-' || c == '_'
}

// ─── extract classes from one selector entry ─────────────────────────────

_css_extract_classes :: proc(
	entry_text: string,
	abs_start: int,
	p: ^Css_Parser,
) -> (classes: [dynamic]string, lns: [dynamic]int, cols: [dynamic]int, safe: bool) {
	safe = true
	i := 0
	n := len(entry_text)

	for i < n {
		c := entry_text[i]
		switch {
		case c == '.':
			i += 1
			cs := i
			for i < n && _css_ident(entry_text[i]) { i += 1 }
			if i > cs {
				append(&classes, strings.clone(entry_text[cs:i]))
				ln, col := _css_lc(p, abs_start + cs)
				append(&lns, ln)
				append(&cols, col)
			}
		case c == ':':
			i += 1
			if i < n && entry_text[i] == ':' { i += 1 } // pseudo-element
			for i < n && (_css_ident(entry_text[i]) || entry_text[i] == '-') { i += 1 }
			if i < n && entry_text[i] == '(' {
				d := 1; i += 1
				for i < n && d > 0 {
					if entry_text[i] == '(' { d += 1 }
					else if entry_text[i] == ')' { d -= 1 }
					i += 1
				}
			}
		case c == '[':
			safe = false
			d := 1; i += 1
			for i < n && d > 0 {
				if entry_text[i] == '[' { d += 1 }
				else if entry_text[i] == ']' { d -= 1 }
				i += 1
			}
		case c == '#':
			safe = false; i += 1
			for i < n && _css_ident(entry_text[i]) { i += 1 }
		case c == '*':
			safe = false; i += 1
		case c == ' ' || c == '\t' || c == '\n' || c == '\r':
			i += 1
		case c == '>' || c == '~' || c == '+':
			i += 1
		case (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_':
			safe = false
			for i < n && _css_ident(entry_text[i]) { i += 1 }
		case:
			i += 1
		}
	}
	return
}

// ─── split selector list ─────────────────────────────────────────────────

_css_commit_entry :: proc(
	entries: ^[dynamic]Sel_Entry,
	piece: string,
	raw_start: int, // index in selector text
	base_offset: int, // file offset of selector text start
	p: ^Css_Parser,
) {
	if len(piece) == 0 { return }
	ts, te := 0, len(piece)
	for ts < te && _css_ws(piece[ts]) { ts += 1 }
	for te > ts && _css_ws(piece[te - 1]) { te -= 1 }
	if te <= ts { return }

	trimmed := piece[ts:te]
	abs_s := base_offset + raw_start + ts
	abs_e := base_offset + raw_start + te

	classes, lns, cols, safe := _css_extract_classes(trimmed, abs_s, p)
	// Classless entries (e.g. bare `button`, `a`, `*`) must still be recorded
	// so the rewriter knows to KEEP them when pruning sibling class entries.
	// They are never removable (safe=false guarantees that).
	if len(classes) == 0 {
		safe = false
	}

	append(entries, Sel_Entry{
		text        = trimmed,
		abs_start   = abs_s,
		abs_end     = abs_e,
		classes     = classes,
		class_lines = lns,
		class_cols  = cols,
		safe        = safe,
	})
}

_css_parse_entries :: proc(p: ^Css_Parser, text: string, base_offset: int) -> [dynamic]Sel_Entry {
	entries := make([dynamic]Sel_Entry)
	pd, bd := 0, 0
	i, start := 0, 0
	n := len(text)

	for i <= n {
		c := byte(0)
		if i < n { c = text[i] }

		if c == '(' { pd += 1 }
		else if c == ')' && pd > 0 { pd -= 1 }
		else if c == '[' { bd += 1 }
		else if c == ']' && bd > 0 { bd -= 1 }
		else if (c == ',' && pd == 0 && bd == 0) || i == n {
			_css_commit_entry(&entries, text[start:i], start, base_offset, p)
			start = i + 1
		}
		i += 1
	}
	return entries
}

// ─── at-rule keyword reader ───────────────────────────────────────────────

_css_read_ident :: proc(p: ^Css_Parser) -> string {
	start := p.pos
	for p.pos < len(p.data) && (_css_ident(p.data[p.pos]) || p.data[p.pos] == '-') {
		_css_adv(p)
	}
	return string(p.data[start:p.pos])
}

// Skip to ';' or '{', without consuming the delimiter
_css_skip_to_semi_or_block :: proc(p: ^Css_Parser) {
	for p.pos < len(p.data) {
		c := p.data[p.pos]
		if c == '/' && _css_peek(p, 1) == '*' { p.pos += 2; p.col += 2; _css_skip_block_comment(p); continue }
		if c == '/' && _css_peek(p, 1) == '/' { p.pos += 2; p.col += 2; _css_skip_line_comment(p); continue }
		if c == '"' || c == '\'' { _css_adv(p); _css_skip_string(p, c); continue }
		if c == ';' || c == '{' { break }
		_css_adv(p)
	}
}

// ─── main recursive parse ────────────────────────────────────────────────

// Parse stylesheet-level rules, stopping at } or end.
_css_parse_rules :: proc(p: ^Css_Parser, rules: ^[dynamic]Css_Rule) {
	n := len(p.data)
	for p.pos < n {
		_css_skip_ws(p)
		if p.pos >= n { break }
		c := p.data[p.pos]

		if c == '}' { break } // caller consumes

		if c == '@' {
			_css_adv(p) // skip @
			kw := _css_read_ident(p)

			switch kw {
			case "media", "supports", "layer", "container":
				// find { then recurse
				_css_skip_to_semi_or_block(p)
				if p.pos < n && p.data[p.pos] == '{' {
					_css_adv(p) // skip {
					_css_parse_rules(p, rules)
					if p.pos < n && p.data[p.pos] == '}' { _css_adv(p) }
				} else if p.pos < n && p.data[p.pos] == ';' {
					_css_adv(p)
				}
			case "keyframes", "-webkit-keyframes", "-moz-keyframes", "-o-keyframes":
				_css_skip_to_semi_or_block(p)
				if p.pos < n && p.data[p.pos] == '{' { _css_skip_block(p) }
				else if p.pos < n { _css_adv(p) }
			case "font-face", "property", "charset", "import", "namespace",
			     "font-feature-values", "counter-style", "page":
				_css_skip_to_semi_or_block(p)
				if p.pos < n && p.data[p.pos] == '{' { _css_skip_block(p) }
				else if p.pos < n && p.data[p.pos] == ';' { _css_adv(p) }
			case:
				// Unknown at-rule: skip to ; or block
				_css_skip_to_semi_or_block(p)
				if p.pos < n && p.data[p.pos] == '{' { _css_skip_block(p) }
				else if p.pos < n && p.data[p.pos] == ';' { _css_adv(p) }
			}
			continue
		}

		// Regular rule
		sel_text, sel_start, sel_end, has_danger := _css_collect_selector(p)

		if p.pos >= n || p.data[p.pos] != '{' {
			// Not a rule (maybe a stray semicolon)
			if p.pos < n { _css_adv(p) }
			continue
		}

		if strings.trim_space(sel_text) == "" {
			_css_skip_block(p)
			continue
		}

		block_start := p.pos
		_css_skip_block(p)
		block_end := p.pos

		rule := Css_Rule{
			file        = p.file,
			sel_start   = sel_start,
			sel_end     = sel_end,
			block_start = block_start,
			block_end   = block_end,
			has_danger  = has_danger,
		}

		if !has_danger {
			rule.entries = _css_parse_entries(p, sel_text, sel_start)
		}

		if !has_danger && len(rule.entries) > 0 {
			append(rules, rule)
		}
	}
}

// ─── public API ──────────────────────────────────────────────────────────

parse_css_file :: proc(path: string) -> (fr: File_Rules, ok: bool) {
	data, read_err := os.read_entire_file_from_path(path, context.allocator)
	if read_err != nil { return {}, false }

	content_str := string(data)
	if strings.contains(content_str, "@tailwind") || strings.contains(content_str, "@apply") {
		delete(data)
		return {}, true // safe skip: tailwind file
	}

	p := _css_new(data, path)
	rules := make([dynamic]Css_Rule)
	_css_parse_rules(&p, &rules)

	return File_Rules{
		path    = strings.clone(path),
		content = data,
		rules   = rules,
	}, true
}