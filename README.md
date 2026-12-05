# PlantView.nvim

A VimTeX-like PlantUML workflow for Neovim: edit a `.puml` file and PlantView
compiles it in the background, keeps the last good artifact, puts errors in
the location list and opens the result on request.

```
nvim architecture.puml
# edit the diagram ...
# PlantView compiles it automatically -> .plantview/architecture.pdf
:PlantViewOpen
```

* Fully asynchronous (`vim.system()` + `vim.uv` timers). Neovim never blocks.
* Debounced automatic compilation with per-buffer state, cancellation and
  generation tracking, so stale results never replace newer ones.
* PDF by default; PNG, SVG, ASCII (`txt`) and Unicode ASCII (`utxt`).
* Atomic output publication: a failed or cancelled compilation never
  overwrites or corrupts the last good artifact.
* Diagnostics via `vim.diagnostic` and the location list, with distinct
  reporting for syntax errors, a missing compiler or Java runtime, timeouts,
  crashes and cancelled jobs.
* No dependencies beyond Neovim and PlantUML. No Python, no Node.js.

## Requirements

| Dependency | Notes |
|------------|-------|
| Neovim **0.10+** | Uses `vim.system()`, `vim.uv`, `vim.fs.root()`. Developed and tested on 0.13-dev. |
| `plantuml` executable | Tested with PlantUML 1.2020.02 (Debian/Ubuntu package). Any launcher script that accepts the standard command line works. |
| Java runtime | Required by PlantUML itself. |
| `xdg-open` (Linux) | Used to open PDF/PNG/SVG artifacts unless `viewer.command` is set. |

Linux is the primary platform. On macOS, `open` is used as the default viewer
(untested).

Run `:checkhealth plantview` to verify your setup.

## Installation

[lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "your-name/plantview.nvim",
  ft = "plantuml",
  opts = {}, -- calls require("plantview").setup({})
}
```

Lazy-loading on `ft = "plantuml"` needs the `plantuml` filetype to be
detected before the plugin loads. Neovim does not detect it by itself, so
either add the snippet below to your config or let the plugin load eagerly
(it is cheap: only commands and two autocommands are created at startup).

```lua
vim.filetype.add({ extension = { puml = "plantuml", pu = "plantuml", plantuml = "plantuml", iuml = "plantuml" } })
```

Native packages:

```sh
git clone https://github.com/your-name/plantview.nvim \
  ~/.local/share/nvim/site/pack/plugins/start/plantview.nvim
```

`setup()` is optional; without it the defaults below are used.

### Filetype and syntax highlighting

PlantView registers the `plantuml` filetype for `*.puml`, `*.pu`,
`*.plantuml` and `*.iuml` (only for extensions nothing else has claimed).
Neovim ships no PlantUML syntax file; install e.g.
[aklt/plantuml-syntax](https://github.com/aklt/plantuml-syntax) for
highlighting.

## Configuration

All options with their defaults:

```lua
require("plantview").setup({
  auto_compile = true,          -- default for new buffers (see :PlantViewToggle)
  debug = false,                -- also write the log to stdpath("log")/plantview.log

  compile = {
    format = "pdf",             -- "pdf" | "png" | "svg" | "txt" | "utxt"
    debounce = 1000,            -- ms of inactivity before an automatic compilation
    on_change = true,           -- compile automatically after edits (debounced)
    on_save = true,             -- compile when the buffer is written
    save_before_compile = true, -- write modified buffers before compiling
    timeout = 30000,            -- ms; the job is killed afterwards
    notify_success = false,     -- notify on successful *automatic* compilations
  },

  output = {
    directory = ".plantview",   -- relative to the project root, or absolute
    clean_on_exit = false,      -- delete artifacts generated in this session on exit
    root_markers = { ".git", ".hg", ".svn", ".plantview" },
  },

  compiler = {
    backend = "executable",     -- the only backend in this release
    executable = "plantuml",    -- name in $PATH or a path (~ is expanded)
    args = {},                  -- extra arguments, e.g. { "-charset", "UTF-8" }
  },

  viewer = {
    auto_open = false,          -- open the artifact after the first successful compile
    command = nil,              -- nil (system default) | "zathura" | { "feh", "-x" }
                                -- | function(path, format) ... end
  },

  diagnostics = {
    enabled = true,             -- vim.diagnostic + location list
    location_list = true,
    notify = true,              -- notify on failures
  },
})
```

Configuration is validated. Unknown keys, wrong types and invalid values
raise an error that lists every problem, for example:

```
plantview: invalid configuration:
  - compile.format: expected one of: pdf, png, svg, txt, utxt, got "jpg"
  - compiler.args: expected list of strings, got "-v" (string)
```

Lists (`args`, `root_markers`, `viewer.command`) replace the default; they
are not merged element by element.

## Commands

| Command | Description |
|---------|-------------|
| `:PlantViewCompile [format]` | Compile now. With a format (`pdf`, `png`, `svg`, `txt`, `utxt`; completion available), switch the buffer to that format; later automatic compilations and `:PlantViewOpen` use it too. |
| `:PlantViewOpen` | Open the artifact of the current format. If it does not exist yet, compile first and open on success. |
| `:PlantViewStop` | Cancel the running compilation and any pending automatic compilation. Automatic compilation stays enabled. |
| `:PlantViewToggle` | Toggle automatic compilation for the buffer. Enabling it compiles right away if the artifact is out of date. |
| `:PlantViewClean` | Delete the current file's artifacts (all formats). |
| `:PlantViewClean!` | Delete all PlantView artifacts in the project's output directory. Only files with artifact extensions and PlantView staging directories are removed; other files are kept. Refuses to run if the output directory is the project root, an ancestor of it, `/` or `$HOME`. |
| `:PlantViewInfo` | Show compiler path/version, project root, output paths, status, the last command line, exit code and compiler output. Press `q` to close. |

All commands act on the current buffer and report an error when it is not a
PlantUML buffer (`:PlantViewInfo` works everywhere).

## Lua API

```lua
local pv = require("plantview")
pv.setup(opts)
pv.compile()                    -- or pv.compile({ format = "svg", bufnr = 0 })
pv.open()
pv.stop()
pv.toggle()                     -- returns the new state
pv.clean()                      -- or pv.clean({ all = true })
pv.info()
pv.status(bufnr)                -- table or nil, see below
pv.statusline(bufnr)            -- "PlantUML pdf ok", "" when not attached
```

Action functions return `ok, message` and report problems with
`vim.notify`, so they can be mapped directly.

### Keymaps (optional)

PlantView defines no mappings. Example:

```lua
vim.api.nvim_create_autocmd("FileType", {
  pattern = "plantuml",
  callback = function(ev)
    local map = function(lhs, rhs, desc)
      vim.keymap.set("n", lhs, rhs, { buffer = ev.buf, desc = desc })
    end
    map("<localleader>ll", "<cmd>PlantViewToggle<cr>", "PlantView: toggle auto compile")
    map("<localleader>lc", "<cmd>PlantViewCompile<cr>", "PlantView: compile")
    map("<localleader>lv", "<cmd>PlantViewOpen<cr>", "PlantView: view")
    map("<localleader>lk", "<cmd>PlantViewStop<cr>", "PlantView: stop")
    map("<localleader>li", "<cmd>PlantViewInfo<cr>", "PlantView: info")
  end,
})
```

## Output formats

| Format | PlantUML flag | Artifact |
|--------|---------------|----------|
| `pdf`  | `-tpdf` | `<name>.pdf` |
| `png`  | `-tpng` | `<name>.png` |
| `svg`  | `-tsvg` | `<name>.svg` |
| `txt`  | `-txt`  | `<name>.txt` (PlantUML writes `.atxt`; PlantView renames it) |
| `utxt` | `-utxt` | `<name>.utxt.txt` (distinct from `txt`, still a `.txt` file) |

### Where artifacts go

The project root is the nearest ancestor containing one of
`output.root_markers`, or the file's directory if none is found. Artifacts
mirror the source tree below the output directory, so files with the same
name in different directories never collide:

```
project/
├── architecture.puml        -> .plantview/architecture.pdf
├── network/diagram.puml     -> .plantview/network/diagram.pdf
├── storage/diagram.puml     -> .plantview/storage/diagram.pdf
└── .plantview/
```

With an absolute `output.directory` (e.g. `~/.cache/plantview`), the
source's full directory path is mirrored below it, so different projects
cannot collide either.

A file with several `@startuml ... @enduml` blocks produces
`<name>.<ext>` for the first diagram and `<name>_001.<ext>`,
`<name>_002.<ext>`, ... for the others. Leftovers from earlier runs with more
diagrams are removed.

Every compilation writes into a private staging directory next to the
artifact and moves the results into place with an atomic `rename()` only if
it succeeded and is still the newest compilation of that buffer. PlantUML
writes an "error image" when a diagram is invalid; that image is never
published, and the previous good artifact stays in place (marked *stale*).

## Automatic compilation

1. PlantView attaches when a buffer gets the `plantuml` filetype. Nothing is
   compiled on open.
2. Every edit restarts a debounce timer (`compile.debounce`, default 1 s).
3. When the timer fires, the latest buffer contents are compiled:
   * `save_before_compile = true` (default): a modified buffer is written
     with Neovim's own `:write` (honouring `fileformat`, `fileencoding` and
     `BufWrite*` autocommands), then PlantUML compiles the file. While you
     are in insert mode the write is deferred until you leave insert mode.
     PlantView's own write does not trigger a second "on save" compilation.
   * `save_before_compile = false`: the buffer is never written. Its
     contents are piped to `plantuml -pipe` with the working directory set to
     the file's directory, so relative `!include` still resolves. Unmodified
     buffers are compiled from disk.
4. Writing the buffer yourself compiles immediately when `compile.on_save`
   is set.

Each buffer has its own timer, job and state; buffers compile independently.
A new request cancels the buffer's running job (SIGTERM to the whole process
group, SIGKILL after 2 s). Each request and each `:PlantViewStop` increments
the buffer's *generation*, and only a result whose generation is still
current may publish its artifact, status or diagnostics. Deleting or wiping a
buffer cancels its job, closes its timer and removes its autocommands and
diagnostics. On exit, running jobs are terminated and staging directories
removed.

## Diagnostics

On a syntax error PlantView:

* sets `vim.diagnostic` entries (namespace `plantview`, source `plantuml`) on
  the buffer,
* fills the location list of every window showing the buffer (title
  `PlantView: <file>`; `:lopen` to view, `:ll`/`:lnext` to jump). Errors in
  `!include`d files point to those files,
* sends one notification (repeated identical failures during automatic
  compilation are not re-notified; manual compilations always notify).

A successful compilation clears PlantView's diagnostics and empties its
location list. Location lists created by you or other plugins are never
replaced or cleared.

Failures are classified, and the kind is available as
`status().error_kind`:

| Kind | Meaning |
|------|---------|
| `compile_error` | PlantUML rejected the diagram (diagnostics are published) |
| `missing_executable` | `plantuml` not found or not executable |
| `missing_dependency` | PlantUML could not start, e.g. no Java runtime |
| `timeout` | exceeded `compile.timeout` |
| `crash` | Java exception or killed by a signal |
| `no_output` | PlantUML succeeded but produced nothing (no `@startuml`?) |
| `io_error` | output directory could not be created / written |
| `write_error` | the buffer could not be written (e.g. read-only) |
| `no_file` | the buffer has no file name |

Cancelled jobs set the status to `cancelled` and are not reported as errors.

The parser is a list of independent rules (`require("plantview.diagnostics.parser").register(name, fn)`)
covering PlantUML's `-stdrpt:1` report, `Error line N in file: ...`, the
`-pipe` report, "No diagram found" and Java exceptions.

PlantUML 1.2020 crashes (`UnsupportedOperationException: PDF`) when it tries
to render a syntax error *as a PDF*, and prints no location. When this
happens PlantView runs a quick `plantuml -syntax` pass on the same content to
recover the line and message. The original output is shown by
`:PlantViewInfo`.

## Status and statusline

`require("plantview").status(bufnr)` returns `nil` for buffers PlantView is
not attached to, otherwise:

```lua
{
  status = "idle" | "pending" | "compiling" | "success" | "failed" | "cancelled",
  format = "pdf",
  auto = true,            -- automatic compilation enabled
  generation = 3,
  artifact = "/project/.plantview/architecture.pdf", -- last good artifact
  artifacts = { ... },    -- all diagrams of the file
  stale = false,          -- artifact older than the buffer, or last compile failed
  error_kind = nil,       -- see the table above, when status == "failed"
  message = nil,
  duration_ms = 812,
}
```

`statusline()` returns e.g. `PlantUML pdf compiling` or `PlantUML pdf ok*`
(`*` = stale). lualine:

```lua
sections = { lualine_x = { function() return require("plantview").statusline() end } }
```

PlantView also fires `User` autocommands with the status table in
`ev.data`: `PlantViewAttach`, `PlantViewStatus` (every status change),
`PlantViewCompileStarted`, `PlantViewCompileSucceeded`,
`PlantViewCompileFailed`, `PlantViewCompileCancelled`.

## Viewer

`:PlantViewOpen` opens:

* **pdf / png / svg** with `viewer.command` if set (string or list: the
  artifact path is appended; function: called with `(path, format)`),
  otherwise with `xdg-open` (Linux) / `open` (macOS) / `vim.ui.open()`. The
  viewer is started detached and survives Neovim. A viewer that exits with
  an error is reported.
* **txt / utxt** in a read-only scratch buffer in a vertical split (`q`
  closes it). The preview refreshes after every successful compilation while
  it is open, and focus stays in the source window.

Nothing is opened automatically unless `viewer.auto_open = true`, which
opens the viewer once per buffer after the first successful compilation.
Viewers that reload on change (zathura, sioyek, Okular, most image viewers)
then follow every recompilation.

## Troubleshooting

* **`PlantUML not available`**: install PlantUML or set
  `compiler.executable` to its path. `:checkhealth plantview` shows what was
  found.
* **`missing dependency: Cannot find JVM`**: install a Java runtime or fix
  `JAVA_HOME`.
* **PDF output fails with a `NoClassDefFoundError` (`org/apache/batik`,
  `org/apache/fop`)**: some PlantUML distributions ship without the PDF
  libraries. Install them, or use `svg`/`png`.
* **Compilation feels slow**: every run starts a JVM (about 0.5 to 1.5 s).
  Increase `compile.debounce` or set `compile.on_change = false` to compile
  only on save.
* **A formatter changes the file on every automatic save**: PlantView writes
  with `:write`, so `BufWritePre` formatters run. Either accept it, or set
  `save_before_compile = false`.
* **Wrong encoding**: pass `compiler.args = { "-charset", "UTF-8" }` (pipe
  mode always sends UTF-8).
* **Something else**: `:PlantViewInfo` shows the exact command line, exit
  code and compiler output; `debug = true` writes a log to
  `stdpath("log")/plantview.log`.

## Known limitations

* Only the `executable` backend exists (no JAR or Docker backend yet).
* In pipe mode (`save_before_compile = false` with unsaved changes), files
  with several diagrams are not split into separate artifacts: PlantUML
  writes all diagrams to one stream.
* PlantUML line numbers are 0-based in the versions verified (1.2020.02) and
  are converted to 1-based. If a future release changes this, adjust the
  parser rules.
* A file named `foo_001.puml` next to a multi-diagram `foo.puml` shares
  artifact names with `foo.puml`'s second diagram.
* When `save_before_compile` is on and the file was changed by another
  program, Neovim's usual "file changed since reading" confirmation can
  appear on the automatic write.

## Development

```sh
make test                      # all tests (clones plenary.nvim into .tests/ if needed)
make test-file FILE=tests/spec/controller_spec.lua
PLENARY_DIR=~/path/to/plenary.nvim make test
```

Tests run in an isolated Neovim (`--noplugin`, a minimal init and
`NVIM_APPNAME=plantview-test`), independent of your configuration. Most tests
use `tests/fixtures/fake-plantuml`, a deterministic stand-in for PlantUML
(sleep, fail, crash, multi-diagram directives). Tests against the real
`plantuml` run when it is installed.

Module layout:

```
lua/plantview/
├── init.lua            public API
├── config.lua          defaults, schema validation, merging
├── state.lua           per-buffer state records
├── controller.lua      buffer lifecycle, scheduling, generations
├── commands.lua        user commands
├── autocmds.lua        global lifecycle autocommands
├── info.lua            :PlantViewInfo
├── health.lua          :checkhealth plantview
├── compiler/
│   ├── init.lua        compile request -> result (no UI)
│   ├── backend.lua     formats and argv construction (pure)
│   ├── detect.lua      executable resolution, cached version
│   ├── job.lua         vim.system wrapper: timeout, cancel, process groups
│   └── output.lua      output paths, staging, atomic publication, cleaning
├── watcher/
│   ├── init.lua        buffer-local change autocommands
│   └── debounce.lua    vim.uv timer debouncer
├── diagnostics/
│   ├── init.lua        vim.diagnostic + location list
│   └── parser.lua      extensible PlantUML output parser
├── viewer/
│   ├── init.lua        external viewers
│   └── ascii.lua       scratch-buffer preview
└── utils/              path, notify, logger
```

## License

MIT
