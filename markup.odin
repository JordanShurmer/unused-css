package main

import "core:os"
import "core:strings"

scan_markup_file :: proc(path: string, used: ^map[string]bool) {
	data, err := os.read_entire_file_from_path(path, context.allocator)
	if err != nil { return }
	defer delete(data)
	scan_markup_bytes(data, used)
}

scan_markup_bytes :: proc(data: []byte, used: ^map[string]bool) {
	i := 0
	n := len(data)

	for i < n {
		// Try "className" first (longer, so won't false-match "class")
		if i+9 <= n && string(data[i:i+9]) == "className" {
			i += 9
			_extract_class_attr(data, &i, used)
		} else if i+5 <= n && string(data[i:i+5]) == "class" {
			// Make sure next char is =, space, or quote (avoid "classname" etc.)
			peek := byte(0)
			if i+5 < n { peek = data[i+5] }
			if peek == '=' || peek == ' ' || peek == '\t' || peek == '\n' {
				i += 5
				_extract_class_attr(data, &i, used)
			} else {
				i += 1
			}
		} else {
			i += 1
		}
	}
}

_extract_class_attr :: proc(data: []byte, i: ^int, used: ^map[string]bool) {
	n := len(data)

	// skip optional whitespace
	for i^ < n && _mws(data[i^]) { i^ += 1 }
	if i^ >= n { return }

	// expect '='
	if data[i^] != '=' { return }
	i^ += 1

	// skip optional whitespace
	for i^ < n && _mws(data[i^]) { i^ += 1 }
	if i^ >= n { return }

	quote := data[i^]
	if quote != '"' && quote != '\'' && quote != '`' { return }
	i^ += 1

	start := i^
	for i^ < n {
		c := data[i^]
		// For non-template quotes, stop at newline too to avoid runaway matches
		if c == quote { break }
		if quote != '`' && c == '\n' { return }
		i^ += 1
	}

	class_str := string(data[start:i^])
	if i^ < n { i^ += 1 } // skip closing quote

	_add_classes(class_str, used)
}

_add_classes :: proc(s: string, used: ^map[string]bool) {
	i := 0
	n := len(s)
	for i < n {
		for i < n && _mws(s[i]) { i += 1 }
		if i >= n { break }
		j := i
		for j < n && !_mws(s[j]) { j += 1 }
		token := s[i:j]
		if len(token) > 0 {
			if token not_in used^ {
				used[strings.clone(token)] = true
			}
		}
		i = j
	}
}

_mws :: proc(c: byte) -> bool {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r'
}