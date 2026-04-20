package main

import "core:fmt"
import "core:os"
import "core:strings"

_usage :: proc() {
	fmt.println(`uncss — find and remove unused CSS classes

Usage:
  uncss [all] [flags]

Commands:
  (none)   Report unused classes (default)
  all      Remove unused classes from CSS files (destructive — writes .bak)

Flags:
  --ext=<list>          CSS file extensions  (default: .css,.less,.scss,.sass)
  --markup-ext=<list>   Markup extensions    (default: .html,.htm,.jsx,.tsx,.vue,.svelte,.astro,.php,.erb,.hbs,.mustache,.twig,.ejs)
  --ignore=<list>       Dir names to ignore  (default: node_modules,dist,build,.git,.next,vendor,target)
  --keep=<list>         Class-name patterns to ALWAYS keep (glob: * ? within a class)
                        e.g. --keep='btn-*,is-*,*-active,icon-?-lg'
  --no-backup           Skip .bak files when using 'all'
  --json                Machine-readable JSON output
  --yes, -y             Skip confirmation prompt
  -h, --help            Show this help`)
}

_default_css_exts :: proc() -> [dynamic]string {
	t := make([dynamic]string)
	exts := []string{".css", ".less", ".scss", ".sass"}
	for e in exts {
		append(&t, strings.clone(e))
	}
	return t
}

_default_markup_exts :: proc() -> [dynamic]string {
	t := make([dynamic]string)
	exts := []string{
		".html", ".htm", ".jsx", ".tsx", ".vue", ".svelte",
		".astro", ".php", ".erb", ".hbs", ".mustache", ".twig", ".ejs",
	}
	for e in exts {
		append(&t, strings.clone(e))
	}
	return t
}

_default_ignored :: proc() -> [dynamic]string {
	t := make([dynamic]string)
	dirs := []string{"node_modules", "dist", "build", ".git", ".next", "vendor", "target"}
	for d in dirs {
		append(&t, strings.clone(d))
	}
	return t
}

// Parse a comma-separated list of file extensions, normalising each to lower-case
// and ensuring it starts with '.'.
_parse_ext_list :: proc(s: string) -> [dynamic]string {
	t := make([dynamic]string)
	parts := strings.split(s, ",")
	defer delete(parts)
	for p in parts {
		p2 := strings.trim_space(p)
		if len(p2) == 0 { continue }
		// Prepend dot if missing
		ext := p2 if p2[0] == '.' else strings.concatenate([]string{".", p2})
		low := strings.to_lower(ext)
		// free the concatenated string if we allocated one
		if ext != p2 { delete(ext) }
		append(&t, low)
	}
	return t
}

// Parse a comma-separated list of plain names (dir names, etc.).
_parse_name_list :: proc(s: string) -> [dynamic]string {
	t := make([dynamic]string)
	parts := strings.split(s, ",")
	defer delete(parts)
	for p in parts {
		p2 := strings.trim_space(p)
		if len(p2) > 0 { append(&t, strings.clone(p2)) }
	}
	return t
}

parse_args :: proc() -> (cfg: App_Config, ok: bool) {
	cfg.css_exts      = _default_css_exts()
	cfg.markup_exts   = _default_markup_exts()
	cfg.ignored_dirs  = _default_ignored()
	cfg.keep_patterns = make([dynamic]string)

	args := os.args[1:]

	for arg in args {
		switch {
		case arg == "all":
			cfg.apply = true
		case arg == "--no-backup":
			cfg.no_backup = true
		case arg == "--json":
			cfg.json_out = true
		case arg == "--yes" || arg == "-y":
			cfg.yes = true
		case arg == "-h" || arg == "--help":
			_usage()
			os.exit(0)
		case strings.has_prefix(arg, "--ext="):
			delete(cfg.css_exts)
			cfg.css_exts = _parse_ext_list(arg[6:])
		case strings.has_prefix(arg, "--markup-ext="):
			delete(cfg.markup_exts)
			cfg.markup_exts = _parse_ext_list(arg[13:])
		case strings.has_prefix(arg, "--ignore="):
			for s in cfg.ignored_dirs { delete(s) }
			delete(cfg.ignored_dirs)
			cfg.ignored_dirs = _parse_name_list(arg[9:])
		case strings.has_prefix(arg, "--keep="):
			// Append (don't replace) so --keep can be specified multiple times
			extra := _parse_name_list(arg[7:])
			defer delete(extra)
			for p in extra { append(&cfg.keep_patterns, p) }
		case strings.has_prefix(arg, "-"):
			fmt.eprintf("Unknown flag: %s\n", arg)
			_usage()
			return cfg, false
		}
	}
	return cfg, true
}

main :: proc() {
	cfg, ok := parse_args()
	if !ok { os.exit(1) }
	defer config_destroy(&cfg)

	// os.get_working_directory returns (string, Error); string is caller-owned
	cwd, cwd_err := os.get_working_directory(context.allocator)
	if cwd_err != nil {
		fmt.eprintln("Error: cannot determine current directory")
		os.exit(1)
	}
	defer delete(cwd)

	// ── Walk project ─────────────────────────────────────────────────────────
	walk := walk_project(cwd, &cfg)
	defer walk_result_destroy(&walk)

	fmt.fprintf(os.stderr, "Found %d CSS file(s), %d markup file(s)\n",
		len(walk.css_files), len(walk.markup_files))

	// ── Scan markup → collect used class names ────────────────────────────
	used := make(map[string]bool)
	defer {
		for k in used { delete(k) }
		delete(used)
	}
	for path in walk.markup_files {
		scan_markup_file(path, &used)
	}
	fmt.fprintf(os.stderr, "Found %d unique class reference(s) in markup\n", len(used))

	if len(cfg.keep_patterns) > 0 {
		fmt.fprintf(os.stderr, "Applying %d keep pattern(s)\n", len(cfg.keep_patterns))
	}

	// ── Parse CSS files → extract rules ───────────────────────────────────
	file_rules_list := make([dynamic]File_Rules)
	defer {
		for &fr in file_rules_list { file_rules_destroy(&fr) }
		delete(file_rules_list)
	}
	for path in walk.css_files {
		fr, fok := parse_css_file(path)
		if !fok { continue }
		if len(fr.rules) > 0 {
			append(&file_rules_list, fr)
		} else if fr.path != "" {
			file_rules_destroy(&fr)
		}
	}
	fmt.fprintf(os.stderr, "Parsed %d CSS file(s) with rules\n", len(file_rules_list))

	// ── Expand `used` with classes matching any --keep pattern ────────────
	// We walk every class defined in CSS; any name matching a keep pattern
	// is injected into `used` so later logic treats it as referenced.
	if len(cfg.keep_patterns) > 0 {
		pats := cfg.keep_patterns[:]
		kept_count := 0
		for &fr in file_rules_list {
			for &rule in fr.rules {
				for &entry in rule.entries {
					for cls in entry.classes {
						if cls in used { continue }
						if class_is_kept(cls, pats) {
							used[strings.clone(cls)] = true
							kept_count += 1
						}
					}
				}
			}
		}
		fmt.fprintf(os.stderr, "Kept %d class(es) via --keep patterns\n", kept_count)
	}

	// ── Dispatch ──────────────────────────────────────────────────────────
	if cfg.apply {
		// Ask for confirmation unless --yes or --no-backup was given
		if !cfg.yes && !cfg.no_backup {
			fmt.print("This will modify CSS files in place (backups written as .bak). Continue? [y/N] ")
			buf: [4]byte
			n, _ := os.read(os.stdin, buf[:])
			ans := strings.to_lower(strings.trim_space(string(buf[:n])))
			defer delete(ans)
			if ans != "y" && ans != "yes" {
				fmt.println("Aborted.")
				os.exit(0)
			}
		}
		rewrite_files(file_rules_list[:], used, &cfg)
	} else {
		print_report(file_rules_list[:], used, cfg.json_out)
	}
}