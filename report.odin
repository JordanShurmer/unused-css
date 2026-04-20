package main

import "core:fmt"
import "core:slice"
import "core:strings"

Unused_Class :: struct {
	name: string,
	file: string,
	line: int,
	col:  int,
}

// Collect all unused classes across all file rules.
// Returns one record per class token, sorted by file → line → col.
collect_unused :: proc(file_rules: []File_Rules, used: map[string]bool) -> [dynamic]Unused_Class {
	result := make([dynamic]Unused_Class)

	for &fr in file_rules {
		for &rule in fr.rules {
			if rule.has_danger { continue }
			for &entry in rule.entries {
				if !entry_is_unused(&entry, used) { continue }
				for i in 0 ..< len(entry.classes) {
					cls := entry.classes[i]
					if cls in used { continue }
					append(&result, Unused_Class{
						name = cls,
						file = fr.path,
						line = entry.class_lines[i],
						col  = entry.class_cols[i],
					})
				}
			}
		}
	}

	// Sort by file, then line, then col
	slice.sort_by(result[:], proc(a, b: Unused_Class) -> bool {
		if a.file != b.file { return a.file < b.file }
		if a.line != b.line { return a.line < b.line }
		return a.col < b.col
	})

	return result
}

// Returns true when ALL classes in the entry are absent from `used`.
// An entry with zero classes is never considered unused.
entry_is_unused :: proc(entry: ^Sel_Entry, used: map[string]bool) -> bool {
	if len(entry.classes) == 0 { return false }
	for cls in entry.classes {
		if cls in used { return false }
	}
	return true
}

print_report :: proc(file_rules: []File_Rules, used: map[string]bool, as_json: bool) {
	unused := collect_unused(file_rules, used)
	defer delete(unused)

	if as_json {
		_print_json(unused[:])
		return
	}

	for u in unused {
		fmt.printf("%s:%d:%d  .%s\n", u.file, u.line, u.col, u.name)
	}

	// Summary: count unique class names and unique files
	unique_names := make(map[string]bool)
	defer delete(unique_names)
	unique_files := make(map[string]bool)
	defer delete(unique_files)

	for u in unused {
		unique_names[u.name] = true
		unique_files[u.file] = true
	}

	fmt.printf("\n%d unused class(es) across %d file(s)\n", len(unique_names), len(unique_files))
}

_print_json :: proc(unused: []Unused_Class) {
	sb: strings.Builder
	strings.builder_init(&sb)
	defer strings.builder_destroy(&sb)

	strings.write_string(&sb, "[\n")
	for u, i in unused {
		strings.write_string(&sb, "  {")
		strings.write_string(&sb, "\"file\":")
		_json_str(&sb, u.file)
		strings.write_string(&sb, ",\"class\":\".")
		strings.write_string(&sb, u.name)
		strings.write_string(&sb, "\",\"line\":")
		strings.write_int(&sb, u.line)
		strings.write_string(&sb, ",\"col\":")
		strings.write_int(&sb, u.col)
		strings.write_string(&sb, "}")
		if i < len(unused) - 1 { strings.write_string(&sb, ",") }
		strings.write_string(&sb, "\n")
	}
	strings.write_string(&sb, "]\n")
	fmt.print(strings.to_string(sb))
}

_json_str :: proc(sb: ^strings.Builder, s: string) {
	strings.write_byte(sb, '"')
	for c in s {
		switch c {
		case '"':  strings.write_string(sb, "\\\"")
		case '\\': strings.write_string(sb, "\\\\")
		case '\n': strings.write_string(sb, "\\n")
		case '\r': strings.write_string(sb, "\\r")
		case '\t': strings.write_string(sb, "\\t")
		case:      strings.write_rune(sb, c)
		}
	}
	strings.write_byte(sb, '"')
}