#set document(title: "bloodcirculation · User and testing guide", author: "bloodcirculation")
#let ink = rgb("#202027")
#let soft = rgb("#565963")
#let accent = rgb("#b51436")
#let linecolor = rgb("#dedee4")
#let wash = rgb("#f5f5f8")
#let band(body) = text(font: "Avenir Next", weight: 650, size: 8.7pt, tracking: 0.075em, fill: accent, body)
#let small(body) = text(size: 9pt, fill: soft, body)
#let hairline() = line(length: 100%, stroke: 0.55pt + linecolor)
#set page(paper: "us-letter", margin: (x: 50pt, top: 62pt, bottom: 56pt),
  header: [
    #text(font: "Avenir Next", weight: 750, size: 11pt)[bloodcirculation]
    #h(1fr)#band[MACOS  /  0.1.0]
    #v(-2pt)#hairline()
  ],
  footer: context [
    #hairline()#v(-1pt)
    #small[User and testing guide  #h(4pt) · #h(4pt)  Local build]
    #h(1fr)#small[#counter(page).display("1 / 1", both: true)]
  ],
)
#set text(font: "Helvetica Neue", size: 10.8pt, fill: ink, lang: "en")
#set par(leading: 0.56em, spacing: 0.83em)
#show raw: set text(font: "Menlo", size: 9.3pt)
#show raw.where(block: true): it => block(width: 100%, fill: wash, radius: 5pt,
  inset: (x: 12pt, y: 9pt), above: 7pt, below: 8pt, breakable: false)[
  #set par(leading: 0.42em)
  #it
]
#show heading: set text(font: "Avenir Next", weight: 700)
#show heading.where(level: 1): set text(size: 26pt, tracking: -0.02em)
#show heading.where(level: 2): set text(size: 14pt)
#show heading.where(level: 2): set block(above: 15pt, below: 5pt)
#show link: set text(fill: accent)
#let title(kicker, name) = [
  #band(kicker)
  #v(-4pt)
  #heading(level: 1, name)
  #v(1pt)
]
#let note(body) = block(width: 100%, inset: (x: 13pt, y: 10pt), radius: 5pt,
  fill: rgb("#fff2f4"), above: 10pt, below: 8pt, body)
#let rows(widths, heads, ..rest) = {
  set text(size: 10pt)
  table(columns: widths, inset: (x: 7pt, y: 6pt),
    stroke: (x: none, top: none, bottom: 0.5pt + linecolor),
    fill: (_, y) => if y == 0 { wash },
    table.header(..heads.map(x => text(size: 9pt, weight: "bold", fill: soft, x))),
    ..rest.pos()
  )
}

#grid(columns: (1fr, 75pt), align: (left + horizon, right + horizon), [
  #band[01   /   FIRST RUN]
  #v(-7pt)
  = bloodcirculation
], image("docs/icon.png", width: 75pt, alt: "Red tile with a white split window"))
#text(size: 13pt)[A macOS tiling window manager written in Blood. Arrange windows across displays, move between workspaces and keep your Spaceman shortcuts.]

== Build and preview
Build with Xcode command line tools and Blood 0.0.22 on Apple silicon. Use Python 3.11 or later for installation and tests. The app targets macOS 14 and was tested on macOS 27.3. Run these commands from the repository root.
```sh
make -j2
build/bloodcirculation --playground general
```
The playground uses sample data. Close it to return to the shell. To inspect the UI without opening a window, run `make scenes` and look in `build/scenes`.

== Preview your Spaceman settings
```sh
build/bloodcirculation import-spaceman --dry-run
```
For a standalone import, omit `--dry-run`. The importer checks Spaceman’s Application Support folder, then `~/.config/spaceman/config.toml`. It also accepts a path. It preserves comments and refuses to replace a different file. The switch script below handles the import for you.

== Install for your account
```sh
make install
export PATH="$HOME/.local/bin:$PATH"
```
The installer verifies the signature, copies the app to `~/Applications/` and links the CLI at `~/.local/bin/bloodcirculation`. It leaves the agent stopped. If you have no other window manager running, start it with `open "$HOME/Applications/bloodcirculation.app"`. For a ZIP, run `make archive`.

== Try bloodcirculation for this session
```sh
./scripts/switch-wm blood --dry-run
./scripts/switch-wm blood
```
#note[*To switch back,* run `./scripts/switch-wm spaceman`. Use `./scripts/switch-wm status` to check both apps or `./scripts/switch-wm toggle` to alternate. Login items stay unchanged.]

On first launch, allow bloodcirculation under System Settings → Privacy & Security → Accessibility. The script waits up to two minutes and resumes with your own rules. Press Control-C during the prompt to cancel and return to Spaceman. See page 4 for recovery.

#pagebreak()
#title[02   /   DAILY USE][Windows and workspaces]
Workspaces group windows on each display. Switching reveals the selected group and parks windows from the previous one. The workspace HUD shows icons or miniature layouts. Right-click an app icon there to change its rules.
#align(center, image("docs/workspaces.png", width: 87%, alt: "Sample workspace HUD with workspace 1 selected and four other workspaces"))

== Default shortcuts
These assume the default Option modifier. Imported bindings take precedence. Run `bloodcirculation key-plan` to see the active mapping without registering global keys.
#rows((1.05fr, 1.2fr, 1.16fr), ([Hold Option], [Action], [Add Shift]),
  [1–9, 0], [Switch to 1–10], [Send focused window],
  [Enabled letter], [Switch to that workspace], [Send focused window],
  [Tab], [Return to previous workspace], [Move workspace to next display],
  [Grave accent], [Focus next window], [Focus previous window],
  [H, J, K, L], [Focus left, down, up, right], [Reorder in that direction],
  [Slash], [Toggle split axis], [—],
  [Minus, equals], [Shrink, grow], [—],
  [Space], [—], [Toggle floating],
  [F], [—], [Toggle fullscreen layout],
)
Pressing the current workspace key again cycles tiles. Lettered workspaces can take a key that a directional or layout command would otherwise use. Check Settings → Shortcuts after enabling a letter. `defaults = false` in `[shortcuts]` limits normal bindings to the ones you define.

== Choose a layout
*Dwindle* splits along a tile’s longer side. *Columns* places new tiles side by side. Settings let you adjust gaps and limit the size of a lone tile. A pinned window floats across workspaces on its display.

Drag a tile onto the center of another tile to swap them, or near its edge to split. An outline previews the drop. Drag a shared boundary to resize both sides.

== Trackpad and Labs
Three-finger horizontal swipes step through occupied workspaces under the pointer. Choose four fingers, adjust the threshold or disable swipes under General. The optional scrub mode previews multiple destinations and commits on lift.

Labs also includes focus on hover, a focus border, inactive display dimming, an Option-Shift window overlay, Activity and a Command-Tab switcher. With Scratchpad enabled, Option-Shift-Backslash stashes the focused window and Option-Backslash summons or hides it.

#pagebreak()
#title[03   /   CONFIGURATION][Route apps and set shortcuts]
Settings and the CLI edit the same file. Start from `config.example.toml` for a complete sample. The agent watches for edits. These inspection commands leave settings unchanged.
```sh
bloodcirculation config path
bloodcirculation config check
bloodcirculation config show --json
bloodcirculation rules list --json
bloodcirculation workspaces list --json
bloodcirculation displays
```

== A small configuration
This example assigns workspace 3 to the main screen, routes every Safari window there and adds a shortcut to equalize the current split. Merge the relevant entries into your existing tables.
```toml
version = 1

[[workspaces]]
workspace = 3
monitor = "main"

[[rules]]
bundle_id = "com.apple.Safari"
action = "route"
workspace = 3
windows = "all"

[shortcuts.bindings]
"ctrl+alt+b" = "balance"
```

*Rules apply in order.* The first match wins. Narrow a rule with `title` or `title_contains`. Omit `windows` to route only the first new window. Other actions are `float`, `pin`, `tile` and `ignore`. Use `none` as a shortcut command to unbind a chord.

== Displays and launch apps
The default shared pool places 1–5 on main and 6–10 on secondary. Select a display by role, name or UUID. Set `per_display_workspaces = true` in `[settings]` for independent sets of 1–10. A workspace’s `launch` bundle ID can open an app when you visit and it has no windows. Assign or use an A–Z workspace to enable it. The `workspace_order` list changes traversal order without enabling letters.

== Commands for the focused window
```sh
bloodcirculation ctl move 3 --follow
bloodcirculation ctl move-tab 2
bloodcirculation ctl resize width 1100
```
The app must support detaching a tab into its own window for `move-tab` to work.

#pagebreak()
#title[04   /   OPERATION][Control and recovery]
The `ctl` commands below communicate with the running agent. Use `bloodcirculation ctl --help` for all commands and `bloodcirculation open rules` for Settings. A link such as `bloodcirculation://settings/general` opens the corresponding pane.
```sh
bloodcirculation ctl status
bloodcirculation ctl settings
bloodcirculation ctl debug
bloodcirculation ctl return-apps-home --dry-run
```

== Launcher actions
The two `bloodcirculation-*.sh` actions live in `scripts/` and the app’s `Contents/Resources/Actions/`. To share launcher shortcuts, send each action to the manager whose `ctl status` reports `automatic`.

*Return apps home* runs `ctl return-apps-home`. It moves eligible open apps to their first unconditional route in one operation. It skips title-specific routes and apps already in place. Preview with `--dry-run`. *Workspace to next display* runs `ctl move-workspace next` and saves the new monitor assignment.

== Switching and recovery
With both apps installed, `scripts/switch-wm blood` checks that both CLIs interpret the same Spaceman file identically. It copies the TOML into bloodcirculation’s own folder, saving any differing file there as `config.toml.*.bak`. Returning to Spaceman leaves its settings intact. The script waits for window restoration and exit before opening the other app. If startup fails, it tries to restart the previous manager.

For manual control, use these steps.
+ Run `bloodcirculation ctl pause`. Wait for `ctl status` to show `mode` as `paused` and `busy` as `false`. Check that your parked windows have returned. Use `ctl resume` to continue.
+ To switch back, run `bloodcirculation ctl quit`. Wait for exit before reopening Spaceman. Check both apps’ login items before enabling automatic startup. The `ctl restart` command exits after restoration and leaves relaunch to the caller.
+ If a window is missing, check Accessibility and let the app retry. Keep `parked-windows.json` in place. After a forced exit, relaunch bloodcirculation on its own so it can read pending records. Use `bloodcirculation ctl restore-command-tab` to re-enable the native switcher even if the agent has stopped.

== State and diagnostics
Data lives in `~/Library/Application Support/bloodcirculation/`. Keep it private. Relaunch matching can store titles and document paths in `window-memory.json`. The agent records original frames before parking, then waits for confirmation before clearing the entries. If a window lives on another macOS Space, visit that Space so a pending restore can finish.

Mark unexpected behavior with `bloodcirculation ctl wrong`, then run `bloodcirculation doctor 24` to review the last day. `snapshot` and `retile` read your desktop. Adding `--apply` to `retile`, `run` or `watch` permits real window changes.

#note[*Updates are manual.* The local bundle uses an ad hoc signature and has no release feed. The channel preference is retained. Quit the app, rebuild and run `make install` to upgrade. macOS may require Accessibility approval again after a rebuild.]

#pagebreak()
#title[05   /   DEVELOPMENT][Verify without taking over]
Blood owns the window model, layouts, rule evaluation, command handling, recovery and agent loop. The Objective-C adapter provides AppKit views, input and Accessibility operations. C connects the adapter, files and local socket. Building and running the app requires no Rust toolchain.

== Start with an isolated desktop
Run this in zsh or Bash from the repository after `make`. These commands create a temporary state directory and use the fixture’s windows. The parentheses keep the environment changes local.
```sh
(
  set -eu
  state=$(mktemp -d /tmp/bc.XXXXXXXX)
  export BLOODCIRCULATION_APPLICATION_SUPPORT="$state"
  unset BLOODCIRCULATION_CONFIG BLOODCIRCULATION_MANAGED_DISPLAY
  build/bloodcirculation simulate tests/fixtures/desktop.json --step &
  worker=$!
  trap 'kill "$worker" 2>/dev/null || true' EXIT
  for n in {1..100}
  do [ -S "$state/control.sock" ] && break || sleep 0.05
  done
  build/bloodcirculation ctl status
  build/bloodcirculation ctl switch 3
  build/bloodcirculation ctl quit
  wait "$worker"
  trap - EXIT
)
```
Keep agent and CLI on the same support path. `BLOODCIRCULATION_CONFIG` overrides the TOML path. `BLOODCIRCULATION_MANAGED_DISPLAY` accepts `main`, `secondary` or `both` (default).

== Repeat the checks
```sh
make check test
blood test --release
make package-test
python3 tools/actions.py --extended -j2
python3 tools/config_compat.py
python3 tools/replays.py --seeds 1000
```
The last two commands use the reference `spaceman` CLI on PATH. The recorded suite matched 2,475 traces and 27,668 states, including focus, geometry, command outcomes, tiles and floats. An additional local check matched 3,952 shortcut states and 992 rule states. Replay matched 20,022 cycles. Tests also cover rollback, lost shortcuts, stale identities, partial trackpad reports and recovery after interruption.

`make frame-test` is a separate Accessibility test. It targets only two transparent test panels it creates. `make guide` builds this PDF with Typst.

#note[*Before enabling launch at login,* try hotkeys, moving a tab, trackpad swipes, display reconnects, sleep and wake, Spaces, and pause and restore. These behaviors still need a live session with your apps.]

#pagebreak()
#title[06   /   MEASUREMENTS][Performance on one Mac]
Tested on 26 December 2026 on an Apple M5 Pro running macOS 27.3 arm64, with Spaceman 0.3.11 and a release build of bloodcirculation 0.1.0. The nine paired workloads all had a lower median elapsed time in bloodcirculation. Your windows, apps and system load will affect these results.

#let cli = json("benchmarks/cli.json")
#let cycles = json("benchmarks/cycles.json")
#let number(x, digits: 3) = {
  let factor = calc.pow(10, digits)
  let scaled = int(calc.round(x * factor))
  str(calc.quo(scaled, factor)) + "." + str(factor + calc.rem(scaled, factor)).slice(1)
}
#let timing(row, i) = number(row.p50.at(i)) + " / " + number(row.p95.at(i))
#let med(values) = values.sorted().at(calc.quo(values.len(), 2)) / 1000
#let old(field) = med(cycles.map(x => x.spaceman.at(field)))
#let new(field) = med(cycles.map(x => x.bloodcirculation.at(field)))

== Command time including launch
#small[Milliseconds per invocation. Each cell shows the median / 95th percentile. The ratio divides the two medians.]
#rows((1.4fr, 0.46fr, 1.13fr, 1.19fr, 0.48fr),
  ([Workload], [Pairs], [Spaceman], [bloodcirculation], [Ratio]),
  ..cli.cases.map(row => (row.workload, str(row.pairs), timing(row, 0), timing(row, 1),
    number(row.speedup, digits: 2) + "×")).flatten(),
)
Each process ran once to warm up, then in shuffled pairs with balanced order. The first three workloads used an existing config with 31 rules and 36 shortcuts. Replay inputs are synthetic or recorded fixtures. All 11 pairs for each read-only desktop command returned matching JSON. Small samples make tail estimates sensitive to noise.

== In-process simulations
Five alternating rounds used two displays. For 256 stationary windows, each round took 10 warmup cycles and nine batches of 100 fresh observations. The median cycle was #number(old("steady_ns")) µs for Spaceman and #number(new("steady_ns")) µs with unchanged state reuse. Forcing full reconciliation in bloodcirculation took #number(new("reconcile_ns")) µs.

A separate checked scenario added a focused third window on the main display. Median cycle time fell from #number(old("arrival_ns")) µs to #number(new("arrival_ns")) µs. Each run checked focus and all three frames. Spaceman’s original arrival benchmark expected workspace 1 and got 6, so we excluded it. Simulation backends and diagnostic costs differ. These times exclude macOS events, Accessibility and visible animation.

== Reproduce
```sh
python3 tools/bench.py --pairs 51 --bulk 21 --live 11 --out build/cli.json
python3 tools/reference.py /path/to/spaceman-0.3.11 --rounds 5
```
Both tests accept `--config PATH`. The first uses the example config by default. Omit `--live 11` to skip desktop reads. The second uses Cargo to instrument a temporary copy of #link("https://github.com/anomalyco/spaceman/tree/v0.3.11")[Spaceman v0.3.11]. With a config it also tests your shortcuts and rules on simulated apps. Add `--use-display-frames` to match your screen geometry. See `benchmarks/` for timings and `LICENSE` for MIT attribution.
