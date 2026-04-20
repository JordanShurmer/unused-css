package main

// Single selector entry in a comma-separated selector list
Sel_Entry :: struct {
	text:        string,          // trimmed entry text (slice into file data, not owned)
	abs_start:   int,             // byte offset in file of start of trimmed text
	abs_end:     int,             // byte offset in file (exclusive)
	classes:     [dynamic]string, // class names without leading dot (owned)
	class_lines: [dynamic]int,
	class_cols:  [dynamic]int,
	safe:        bool,            // true = only class/combinator tokens => safe to remove
}

sel_entry_destroy :: proc(e: ^Sel_Entry) {
	for s in e.classes { delete(s) }
	delete(e.classes)
	delete(e.class_lines)
	delete(e.class_cols)
}

// A complete CSS rule (selector list + block)
Css_Rule :: struct {
	file:        string,          // interned path (not owned here)
	sel_start:   int,             // byte offset of first char of selector list
	sel_end:     int,             // byte offset of end of selector list (before whitespace + {)
	block_start: int,             // byte offset of {
	block_end:   int,             // byte offset AFTER }
	entries:     [dynamic]Sel_Entry,
	has_danger:  bool,            // contains & / interpolation / @include => skip
}

css_rule_destroy :: proc(r: ^Css_Rule) {
	for &e in r.entries { sel_entry_destroy(&e) }
	delete(r.entries)
}

// All rules from one CSS file
File_Rules :: struct {
	path:    string,    // owned
	content: []byte,   // owned; entries point into this
	rules:   [dynamic]Css_Rule,
}

file_rules_destroy :: proc(fr: ^File_Rules) {
	delete(fr.path)
	delete(fr.content)
	for &r in fr.rules { css_rule_destroy(&r) }
	delete(fr.rules)
}

App_Config :: struct {
	apply:         bool,
	no_backup:     bool,
	json_out:      bool,
	yes:           bool,
	css_exts:      [dynamic]string,
	markup_exts:   [dynamic]string,
	ignored_dirs:  [dynamic]string,
	keep_patterns: [dynamic]string, // glob-ish patterns; * matches any run of class-ident chars
}

config_destroy :: proc(cfg: ^App_Config) {
	for s in cfg.css_exts      { delete(s) }
	for s in cfg.markup_exts   { delete(s) }
	for s in cfg.ignored_dirs  { delete(s) }
	for s in cfg.keep_patterns { delete(s) }
	delete(cfg.css_exts)
	delete(cfg.markup_exts)
	delete(cfg.ignored_dirs)
	delete(cfg.keep_patterns)
}