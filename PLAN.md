# PLAN.md — uncss (caveman)

## Goal
CLI Odin. Find unused CSS classes across project. Two mode:
- `uncss` → print location unused css
- `uncss all` → strip unused css inline (rewrite files)

cwd = project root. No config. Fast. Simple.

## Idea (user)
1. Collect all class selectors from `.css|.less|.scss|.sass`
2. Collect all class tokens referenced in `.html|.htm|.jsx|.tsx|.vue|.svelte|.astro|.php|.erb|.hbs|.mustache|.twig|.ejs`
3. Unused = CSS classes with zero reference in markup
4. Report or remove

Idea OK. Caveats:
- Dynamic classes (`"btn-" + variant`) → false positive. Mitigate w/ prefix match fallback.
- `@apply` (tailwind-ish), `:is()`, `:where()`, attribute selectors → skip safely (keep rule).
- `all` mode destructive → require `--yes` or backup `.bak`.
- LESS/SCSS nesting → real parse hard. V1: treat as CSS-ish, only touch class selectors in flat rules. Skip rules containing `&`, interpolation `${}`/`@{}`, mixins `@include`/`.mixin()`. Keep safety default: if unsure → keep.

## Scope V1
- Class selectors only (`.foo`). No id, tag, attr, pseudo-only.
- Markup scan = regex on `class="..."`, `className="..."`, `:class=`, `class=\`...\``. Good enough. Cheap.
- CSS scan = tiny hand-roll tokenizer. No AST lib in Odin core. Build minimal state machine:
  - skip `/* ... */` comments
  - skip strings `"..."` `'...'`
  - track brace depth; top-level rule = selector list + `{ ... }`
  - split selector list on `,` (respect depth/parens)
  - per selector, extract class idents matching `\.[A-Za-z_][A-Za-z0-9_-]*`
- Unused rule = ALL class selectors in selector list are unused AND selector has no non-class part that could stand alone. Conservative: only drop selector-list entries whose only meaningful token is `.class`. If entry mixed (e.g. `.foo .bar`, `a.foo`) → entry considered used if ANY class in chain is used, else drop entry.
- Drop whole rule only if selector list empty after pruning entries.

## Output
- Default mode:
  ```
  path/to/file.css:LINE:COL  .unused-class
  ```
  Summary: `N unused classes across M files`.
- `all` mode:
  - In place edit. Write original to `file.css.bak` (unless `--no-backup`).
  - Keep original formatting outside removed bytes.

## CLI flags (V1)
- `uncss` default = report
- `uncss all` = apply
- `--ext=css,less,scss` override css exts
- `--markup-ext=html,jsx,tsx,vue,svelte,astro` override markup
- `--ignore=node_modules,dist,build,.git,.next,vendor,target` default ignored dirs
- `--no-backup`
- `--json` machine output

## Odin libs (core + vendor only)
- `core:os` / `core:os/os2` → args, read, write, walk
- `core:path/filepath` → walk, join, ext, glob helpers
- `core:strings` → builders, split, contains, index
- `core:strconv` → nums
- `core:fmt` → output
- `core:io` / `core:bufio` → streaming if needed
- `core:slice` / `core:sort` → dedupe, sort
- `core:mem` → arena allocator (fast, scoped)
- `core:unicode` / `core:unicode/utf8` → ident chars
- `core:text/scanner` → possible helper for tokenizer (optional)
- `core:text/regex` → simple markup class extraction (`class\s*=\s*["'\x60]([^"'\x60]*)`)
- `core:encoding/json` → `--json` output
- `core:flags` → arg parse
- `core:time` → perf timing (optional)
- `core:log` → verbose mode
- NO vendor lib needed. Pure core.

## Data structures
- `Class_Ref { name: string, file: string, line, col: int, rule_start, rule_end, sel_start, sel_end: int }`
- `defined: map[string]([dynamic]Class_Ref)` — class → every definition site
- `used: map[string]bool` — class seen in markup (or dynamic-prefix set)
- `dynamic_prefixes: [dynamic]string` — optional heuristic
- Arena per file for parse temps. Persist only Class_Ref + interned names in global arena.

## Algorithm
1. Parse args.
2. Walk cwd. Skip ignored dirs. Bucket files by ext → css_files, markup_files.
3. Parallel-ish (V1 single thread, `core:thread` later):
   - For each markup file → regex extract class attribute values → split whitespace → insert into `used`.
   - For each css/less/scss file → tokenize → emit rules → for each rule, record Class_Ref for every `.class` in selector list.
4. Compute unused = keys in `defined` not in `used`.
5. Report mode → print sorted by file, line.
6. `all` mode:
   - Group edits per file. Sort edits by offset desc. Splice bytes out.
   - If rule empties → remove whole rule span (incl trailing `\n`).
   - Write `.bak` then new content.

## Tokenizer sketch (CSS-ish)
States: `NORMAL | LINE_COMMENT (// for less/scss) | BLOCK_COMMENT | STRING_D | STRING_S | SELECTOR | BLOCK`
- Track byte offsets for selector start, `{`, matching `}`.
- Detect at-rules `@media`, `@supports`, `@keyframes` → recurse (nested rules inside).
- Skip `@keyframes` inner blocks (idents there are not classes).
- Skip any rule containing `&`, `@include`, `@mixin`, `@extend`, `#{`, `@{` → treat as "used always" (safe).

## Safety rules (default conservative)
- Never remove if file has `@tailwind`, `@apply`, `@layer`, JIT-ish markers.
- Never remove keyframe names.
- Never remove inside `@font-face`, `@property`.
- If class appears in any JS/TS string literal (not just attr) → optional `--scan-strings` flag. Default off (noisy). Maybe V2.

## Milestones
1. Skeleton: arg parse, walk, file buckets. Print counts.
2. Markup class extractor (regex). Dump `used` set.
3. CSS tokenizer + class selector extractor. Dump `defined` map.
4. Diff → report mode done.
5. Rewrite engine + `.bak`. `all` mode done.
6. Flags polish, JSON output, ignore patterns.
7. (Stretch) threads via `core:thread`, benchmarks.

## Out of scope V1
- Full CSS AST
- SCSS/LESS full semantics (variables, mixins resolution)
- Id selectors, attribute selectors
- CSS-in-JS (styled-components, emotion)
- Source maps
- Framework-specific (Tailwind purge, CSS Modules hash names)

## Risks
- False positive removal → mitigated by conservative skip + `.bak` + default report-only.
- Big repos slow → arena + single-pass tokenizer + skip ignored dirs. Threads later.
- Regex on markup miss edge cases (template literals, conditionals) → acceptable V1, flag `--scan-strings` later.

## Deliverables
- `main.odin` — entry, flags, dispatch
- `walk.odin` — dir traversal, ignore
- `markup.odin` — class extraction from markup
- `css.odin` — tokenizer + selector parser + rule spans
- `report.odin` — pretty + JSON output
- `rewrite.odin` — splice + backup
- `ols.json` / `build.sh` — dev ergonomics
- `README.md` — usage

Sonnet next: flesh pseudocode → Odin code per file above.