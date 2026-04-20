package main

import "core:os"
import fp "core:path/filepath"
import "core:strings"

Walk_Result :: struct {
	css_files:    [dynamic]string,
	markup_files: [dynamic]string,
}

walk_result_destroy :: proc(r: ^Walk_Result) {
	for s in r.css_files    { delete(s) }
	for s in r.markup_files { delete(s) }
	delete(r.css_files)
	delete(r.markup_files)
}

walk_project :: proc(root: string, cfg: ^App_Config) -> Walk_Result {
	result: Walk_Result
	_walk_dir(root, cfg, &result)
	return result
}

_walk_dir :: proc(dir: string, cfg: ^App_Config, result: ^Walk_Result) {
	handle, err := os.open(dir)
	if err != nil { return }
	defer os.close(handle)

	infos, rerr := os.read_dir(handle, -1, context.allocator)
	if rerr != nil { return }
	defer os.file_info_slice_delete(infos, context.allocator)

	for info in infos {
		if info.type == .Directory {
			if _dir_ignored(info.name, cfg) { continue }
			_walk_dir(info.fullpath, cfg, result)
			continue
		}

		ext := strings.to_lower(fp.ext(info.name))
		defer delete(ext)

		if _ext_matches(ext, cfg.css_exts[:]) {
			append(&result.css_files, strings.clone(info.fullpath))
		} else if _ext_matches(ext, cfg.markup_exts[:]) {
			append(&result.markup_files, strings.clone(info.fullpath))
		}
	}
}

_dir_ignored :: proc(name: string, cfg: ^App_Config) -> bool {
	for d in cfg.ignored_dirs { if name == d { return true } }
	return false
}

_ext_matches :: proc(ext: string, exts: []string) -> bool {
	for e in exts { if ext == e { return true } }
	return false
}