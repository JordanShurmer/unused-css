package main

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

// An edit: replace bytes [start, end) in the file with replacement text.
// replacement == "" means pure deletion.
Edit :: struct {
	start:       int,
	end:         int,
	replacement: string,
}

rewrite_files :: proc(file_rules: []File_Rules, used: map[string]bool, cfg: ^App_Config) {
	changed := 0
	for &fr in file_rules {
		if _rewrite_one(&fr, used, cfg) { changed += 1 }
	}
	fmt.printf("Rewrote %d file(s).\n", changed)
}

_rewrite_one :: proc(fr: ^File_Rules, used: map[string]bool, cfg: ^App_Config) -> bool {
	edits := make([dynamic]Edit)
	defer delete(edits)

	for &rule in fr.rules {
		if rule.has_danger { continue }
		if len(rule.entries) == 0 { continue }

		// Count entries that are safe to remove
		removable := 0
		for &e in rule.entries {
			if e.safe && entry_is_unused(&e, used) { removable += 1 }
		}
		if removable == 0 { continue }

		if removable == len(rule.entries) {
			// Remove the entire rule block.
			// Walk back past any leading whitespace/tab on the same line so
			// we don't leave dangling indentation on an otherwise empty line.
			start := rule.sel_start
			for start > 0 && (fr.content[start-1] == ' ' || fr.content[start-1] == '\t') {
				start -= 1
			}

			// Eat exactly ONE trailing newline after '}'. We do NOT also eat
			// the preceding newline — that newline belongs to the previous
			// rule's line terminator, and a sibling delete might claim it too,
			// producing overlapping edit ranges that corrupt the splice.
			end := rule.block_end
			if end < len(fr.content) && fr.content[end] == '\n' { end += 1 }

			append(&edits, Edit{start = start, end = end, replacement = ""})
		} else {
			// Rebuild the selector list keeping only entries that are still needed.
			kept := make([dynamic]string)
			defer delete(kept)
			for &e in rule.entries {
				if e.safe && entry_is_unused(&e, used) { continue }
				append(&kept, e.text)
			}
			new_sel := strings.join(kept[:], ",\n")
			append(&edits, Edit{
				start       = rule.sel_start,
				end         = rule.sel_end,
				replacement = new_sel,
			})
		}
	}

	if len(edits) == 0 { return false }

	// Sort edits in descending order of start offset so that applying one edit
	// does not shift the byte positions referenced by later edits.
	slice.sort_by(edits[:], proc(a, b: Edit) -> bool { return a.start > b.start })

	// Start with a copy of the original file bytes.
	result := make([dynamic]byte, len(fr.content))
	copy(result[:], fr.content)

	// Defensive: skip any edit whose range overlaps a later (higher-offset)
	// edit we've already applied. Two sibling whole-rule deletes can in
	// principle both try to eat the same separating newline; dropping the
	// lower-offset one keeps the splice math sound.
	prev_start := len(result) + 1
	for ed in edits {
		if ed.end > prev_start {
			fmt.eprintf("Warning: skipping overlapping edit in %s at [%d,%d)\n",
				fr.path, ed.start, ed.end)
			continue
		}
		if ed.start < 0 || ed.end > len(result) || ed.start > ed.end {
			fmt.eprintf("Warning: skipping invalid edit in %s at [%d,%d) (file len %d)\n",
				fr.path, ed.start, ed.end, len(result))
			continue
		}

		rep     := transmute([]byte)ed.replacement
		rep_len := len(rep)
		old_len := ed.end - ed.start
		delta   := rep_len - old_len

		new_result := make([dynamic]byte, len(result) + delta)
		copy(new_result[:ed.start],            result[:ed.start])
		copy(new_result[ed.start:ed.start+rep_len], rep)
		copy(new_result[ed.start+rep_len:],    result[ed.end:])
		delete(result)
		result = new_result

		prev_start = ed.start
	}

	// Write backup before touching the original.
	if !cfg.no_backup {
		bak_path := strings.concatenate([]string{fr.path, ".bak"})
		defer delete(bak_path)
		if os.write_entire_file(bak_path, fr.content) != nil {
			fmt.eprintf("Warning: could not write backup %s\n", bak_path)
		}
	}

	// Overwrite the CSS file with the pruned content.
	if os.write_entire_file(fr.path, result[:]) != nil {
		fmt.eprintf("Error: could not write %s\n", fr.path)
		delete(result)
		return false
	}

	fmt.printf("Rewrote: %s\n", fr.path)
	delete(result)
	return true
}