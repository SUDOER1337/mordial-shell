# Grid-Based Dashboard Overview Plan (`@Grid-`)

Status: **plan only** — no shell source changes are part of this document.

## 1. Goal and interpretation

Replace the dashboard Home page’s fixed three-column layout with a **Dux-style grid overview**: a set of reusable, resizable, movable cards placed on a cell grid, with user-editable layout persisted in settings.

The dashboard should still feel like Mordial:

- Keep the existing sidebar pages (`Home`/Overview, Agents Chat, Wallpaper).
- Keep the existing `SmartPanel` shell and fixed panel size in the first iteration.
- Use existing `N*` widgets, MD3 color tokens, `Style`, `Color`, `I18n`, and settings migration patterns.
- Preserve Vim-style keyboard navigation principles from `Plans/VIM.md`.

“Grid based overview” is interpreted as the **Overview/home dashboard grid**, not the compositor workspace overview and not the wallpaper grid.

## 2. Current state

### Dashboard shell

`Modules/Panels/Dashboard/DashboardPanel.qml` is a `SmartPanel` with a permanent sidebar rail plus a `StackLayout` of pages:

- Page enum is currently `Home`, `AgentsChat`, `Wallpaper` (`Modules/Panels/Dashboard/DashboardPanel.qml:65-74`).
- Panel size is fixed from `Settings.data.dashboard.panelWidth` / `panelHeight` (`Modules/Panels/Dashboard/DashboardPanel.qml:115-122`).
- The sidebar is a collapsed icon rail (`Modules/Panels/Dashboard/Sidebar.qml:12-39`).
- Home is a hand-placed `GridLayout` with media and notification columns spanning two rows and calendar/quick-settings stacked in the middle (`Modules/Panels/Dashboard/DashboardPanel.qml:279-345`).
- Key presses are forwarded to `activePage` via duck-typed handlers (`Modules/Panels/Dashboard/DashboardPanel.qml:195-238`), but only the wallpaper page currently implements grid navigation.

### Quick settings

`Modules/Panels/Dashboard/Pages/QuickSettingsPage.qml` already resolves dashboard shortcut widgets from settings and loads them via `DashboardWidgetLoader`:

- Entry filtering: `Modules/Panels/Dashboard/Pages/QuickSettingsPage.qml:23-50`.
- Two-column shortcut grid: `Modules/Panels/Dashboard/Pages/QuickSettingsPage.qml:104-141`.
- Registry: `Services/UI/DashboardWidgetRegistry.qml:12-24` and helpers at `Services/UI/DashboardWidgetRegistry.qml:79-100`.

### Settings/schema

- Current schema version is **64**, not 60 (`Commons/Settings.qml:51`).
- Dashboard settings live at `Commons/Settings.qml:503-574`.
- Defaults are at `Assets/settings-default.json:269-338`.
- `dashboard.cards` is a legacy toggle/order list (`Commons/Settings.qml:555-574`, `Assets/settings-default.json:312-337`) and is still read by OSD suppression logic (`Modules/OSD/OSD.qml:187-225`).
- Panel width/height sliders are in `Modules/Panels/Settings/Tabs/Dashboard/AppearanceSubTab.qml:83-109`.
- Migration pattern: add an idempotent step in `migrateRawSettings()` (`Commons/Settings.qml:1213-1234` is an example) and bump `settingsVersion`.

### Reusable visual pieces

These can be adapted rather than rebuilt:

- `Modules/Cards/CalendarMonthCard.qml`
- `Modules/Cards/WeatherCard.qml`
- `Modules/Cards/NotificationCard.qml`
- `Modules/Panels/Dashboard/Pages/MediaPlayerCard.qml`
- `Modules/Panels/Dashboard/Pages/QuickSettingsPage.qml`
- `Widgets/NGridView.qml`, `Widgets/NScrollView.qml`, `Widgets/NBox.qml`, `Widgets/NIconButton.qml`, `Widgets/NContextMenu.qml`
- Existing drag-editor patterns in `Widgets/NSectionEditor.qml:393-410` and `Widgets/NSectionEditor.qml:638-709`

## 3. Reference: dux-shell

Source: <https://github.com/duxlabs-dev/dux-shell> (default branch `master`, QML + Go, MIT).

Relevant upstream files:

- `quickshell/Modules/DDash/DashMetrics.qml`
- `quickshell/Modules/DDash/DashRegistry.qml`
- `quickshell/Modules/DDash/OverviewTab.qml`
- `quickshell/Modules/DDash/Overview/DashCardGrid.qml`
- `quickshell/Modules/DDash/Overview/DashCardSlot.qml`
- `quickshell/Modules/DDash/Overview/Card.qml`
- `quickshell/Common/GridLayout.js`
- `quickshell/tests/dash-grid.test.mjs`

Patterns worth borrowing:

1. **Grid metrics**
   - Default 6 columns, min 3, max 8.
   - Fixed row unit (`96`) and gap-driven geometry.
   - Panel width can be computed from `columns * preferredColumnWidth + gaps + padding`.

2. **Registry-driven cards**
   - Each card definition supplies `id`, `component`, default `w`/`h`, `minW`/`minH`, `maxW`/`maxH`, icon/text, and optional `available`.
   - Cards are added from an “Add widget” menu; built-ins and plugins share the same registry.

3. **Pure layout functions**
   - `packCells()` / `packCards()` assign cells, settle positioned cards down, and support first-fit for unpositioned cards.
   - `fitResize()` and `fitNewCard()` prevent a resize/add from pushing the board past its row budget.
   - `neighborInDirection()` powers arrow-key navigation.
   - `cellAt()` snaps a dragged tile to the nearest cell.
   - Unit tests in `tests/dash-grid.test.mjs` cover overlap, gravity, drag, add, and resize invariants.

4. **Card lifecycle**
   - `DashCardSlot` binds `live` to panel visibility so timers/animations stop when hidden.
   - `interactive` is false while editing.
   - Cards expose `focusTarget`, `clickable`, `handleKeyEvent()`, and `blocksTabNavigation`.
   - Edit chrome supplies drag, resize, options, remove, and size preview.

5. **Persistence**
   - Card placements are stored as a plain array (`id`, `w`, `h`, `col`, `row`, optional `instanceId`/`options`).
   - Removing from the array disables the card; adding from the menu re-enables it.
   - Panel column/row preferences are stored separately per dash tab.

Dux is MIT-licensed. Any ported algorithm should keep a short attribution comment and a note in `CREDITS.md`.

## 4. Proposed design

### 4.1 Page structure

Keep the existing sidebar and page enum for compatibility. The first sidebar entry keeps index `0` and page id `Home`, but its label becomes **Overview**.

Replace the hardcoded `GridLayout` at `Modules/Panels/Dashboard/DashboardPanel.qml:279-345` with:

```text
DashboardPanel
└── StackLayout
    ├── DashboardOverviewPage       // Page.Home
    ├── AgentsChatPage
    └── WallpaperPage
```

`DashboardOverviewPage` owns the grid and sheet/overlay loaders (add menu, card options, detail views).

### 4.2 Panel sizing

Phase 1 keeps the current fixed `panelWidth` / `panelHeight` contract:

- Do **not** remove the sliders at `Modules/Panels/Settings/Tabs/Dashboard/AppearanceSubTab.qml:83-109`.
- `DashboardGridMetrics` computes an effective row unit from the available content height and configured row count:

```text
rowUnit = max(minRowUnit, (availableHeight - gap * (rows - 1)) / rows)
```

This differs from Dux’s fixed `96px` row unit but avoids a breaking panel-size change. It keeps saved layouts stable in cell coordinates while still filling the fixed panel.

Phase 2 (later) may add `overview.autoSizePanel: true` and derive panel width/height from columns/rows, Dux-style. This is explicitly out of scope for the first implementation.

### 4.3 Default grid

Default `columns: 6`, `rows: 5`.

Seed layout:

| Card             | Col | Row |   W |   H | Notes                             |
| ---------------- | --: | --: | --: | --: | --------------------------------- |
| `media`          |   0 |   0 |   2 |   5 | Full-height media card            |
| `calendar`       |   2 |   0 |   2 |   2 | Reuses `CalendarMonthCard`        |
| `quick-settings` |   2 |   2 |   2 |   3 | Wraps current `QuickSettingsPage` |
| `notifications`  |   4 |   0 |   2 |   5 | Reuses `NotificationCard`         |

Optional addable cards for the first release:

- `weather` (`2x2`, only when weather is enabled)
- `system-monitor` (`2x2`)
- `user` (`2x1`)
- `clock` (`2x2`)
- `battery` (`1x1`, only when a battery exists)

Quick settings stays a single resizable card in phase 1. Splitting each shortcut widget into its own grid card is a later phase.

### 4.4 New files

```text
Helpers/DashboardGridLayout.js
Services/UI/DashboardGridMetrics.qml
Services/UI/DashboardOverviewRegistry.qml
Modules/Panels/Dashboard/Overview/DashboardOverviewPage.qml
Modules/Panels/Dashboard/Overview/DashboardCardGrid.qml
Modules/Panels/Dashboard/Overview/DashboardCardSlot.qml
Modules/Panels/Dashboard/Overview/DashboardCard.qml
Modules/Panels/Dashboard/Overview/DashEditChrome.qml
Modules/Panels/Dashboard/Overview/OverviewCards/MediaCard.qml
Modules/Panels/Dashboard/Overview/OverviewCards/CalendarCard.qml
Modules/Panels/Dashboard/Overview/OverviewCards/QuickSettingsCard.qml
Modules/Panels/Dashboard/Overview/OverviewCards/NotificationsCard.qml
Modules/Panels/Dashboard/Overview/OverviewCards/WeatherCard.qml
Modules/Panels/Dashboard/Overview/OverviewCards/SystemMonitorCard.qml
```

Add more `OverviewCards/*` only when needed. Keep the first diff small by adapting existing components through thin wrappers.

All new QML/JS must follow the repo’s file-index and function-header comment rules from `AGENTS.md`.

### 4.5 Roles

#### `Helpers/DashboardGridLayout.js`

Pure, QML-independent functions adapted from Dux `GridLayout.js`:

- `packCells(cards, order, columns, isAvailable)`
- `packCards(cards, order, columns, width, gap, rowUnit, mirror, isAvailable)`
- `overlaps()`, `settle()`, `firstFit()`, `compact()`
- `fitResize(cards, order, columns, rows, index, want, min, isAvailable)`
- `fitNewCard(cards, columns, rows, id, want, min, isAvailable)`
- `cellAt(layout, x, y, cols, rows, rowLimit)`
- `neighborInDirection(rects, index, direction)`
- `nearestStep(edgeFor, from, minStep, maxStep, wanted)`

Start with integer cells. Dux’s half-step/shrink-row/band machinery is not needed for the first version.

Add `Scripts/dev/test-dashboard-grid.mjs` using Node’s built-in `node:test` to cover:

- no overlap after packing;
- resize stays within `rows`;
- add shrinks or is rejected;
- gravity fills holes;
- drag snaps to expected cell;
- arrow navigation picks the nearest card.

This is a new, isolated test file; the project otherwise remains manually validated.

#### `Services/UI/DashboardGridMetrics.qml`

`pragma Singleton`, placed in `qs.Services.UI`:

- `defaultColumns: 6`, `minimumColumns: 3`, `maximumColumns: 8`
- `defaultRows: 5`, `minimumRows: 3`, `maximumRows: 8`
- `minimumRowUnit`
- `gap` derived from `Style.marginS`
- `clampColumns()`, `clampRows()`
- `columnWidth(width, columns)`
- `rowUnitFor(height, rows)`
- `heightForRows(rows, rowUnit)`
- `contentWidth(columns)` / `contentHeight(rows)` helpers

#### `Services/UI/DashboardOverviewRegistry.qml`

`pragma Singleton`, placed in `qs.Services.UI`:

- `cards` definition array with `id`, `component`, `title`, `icon`, `w/h`, `minW/minH`, `maxW/maxH`, `available`.
- `placed`: `Settings.data.dashboard.overview.cards`.
- `addableCards`: available definitions not already placed.
- `entry(id)`, `hasCard(id)`, `defaultSize(id)`, `minSize(id)`, `clampSize(id, w, h)`, `isAvailable(id)`.
- `addCard(id, w, h)`, `removeCard(index)`, `setLayout(cards)`, `resetToDefault()`, `clearAll()`.
- Optional per-card `options`: later, mirroring Dux instance options.

Do not merge this into `DashboardWidgetRegistry.qml`; that registry currently describes **shortcut widgets** (`Services/UI/DashboardWidgetRegistry.qml:12-24`), which have a different lifecycle and are not cards.

#### `DashboardCard.qml`

Base surface for all cards:

```qml
property string entryId
property string instanceId
property var options
property bool live
property bool interactive
property Item focusTarget
property bool clickable
property string tone
signal clicked()
signal optionsRequested(string instanceId)
signal navFocusRequested(bool backwards)
function handleKeyEvent(event) { return false; }
readonly property bool blocksTabNavigation
```

Use `NBox`, `NText`, `NIcon`, `Color.m*`, `Style.radius*`, and `Theme`/`Style` animation durations. Do not use raw QtQuick Controls.

#### `DashboardCardSlot.qml`

Wraps a loader for the card component and injects `entryId`, `instanceId`, `options`, `live`, `interactive`, and `screen`.

Responsibilities:

- Bind `live` to `DashboardPanel.isPanelOpen` (or page visibility) so timers stop when hidden.
- Bind `interactive` to `!editMode`.
- Forward focus via `focusTarget`.
- Forward `clicked` to the grid: when not editing, open the card’s configured page/action.
- Show `DashEditChrome` in edit mode.
- Provide resize preview through `grid.previewSize(index, { w, h })`.

#### `DashboardCardGrid.qml`

Owns the board:

- `sourceItems: DashboardOverviewRegistry.placed`
- `slotLayout: DashboardGridLayout.packCards(...)`
- `Repeater` of `DashboardCardSlot`
- `editMode` property
- `addableEntries` from registry + `fitNewCard`
- drag/resize interaction using `cellAt()` and pixel→cell conversion
- `commitHandler` → `DashboardOverviewRegistry.setLayout(items)` + `Settings.saveImmediate()`
- keyboard methods:
  - `moveCardFocus(direction)`
  - `cycleFocus(backwards)`
  - `requestFocus(backwards)`
  - `handleKeyEvent(event)`

Keep drag/resize geometry in cell coordinates; only convert to pixels at render time.

#### `DashboardOverviewPage.qml`

`FocusScope` that hosts:

- `DashboardCardGrid`
- add-widget menu (`NContextMenu` or existing menu primitive)
- options/detail/editor sheet loaders, loaded only when active
- `editMode` state and a three-dot action in the sidebar/header
- `onPageShown()` hook for focus restore

### 4.6 Settings model

Add to `dashboard` in `Commons/Settings.qml` and `Assets/settings-default.json`:

```json
"overview": {
  "columns": 6,
  "rows": 5,
  "cards": [
    { "id": "media", "w": 2, "h": 5, "col": 0, "row": 0 },
    { "id": "calendar", "w": 2, "h": 2, "col": 2, "row": 0 },
    { "id": "quick-settings", "w": 2, "h": 3, "col": 2, "row": 2 },
    { "id": "notifications", "w": 2, "h": 5, "col": 4, "row": 0 }
  ]
}
```

Card object fields:

- `id` — registry id.
- `instanceId` — only for cards allowing multiples.
- `w`, `h` — cell span.
- `col`, `row` — saved placement.
- `options` — optional per-instance settings (defer if not needed).

Presence in `cards` means enabled. Removal disables; Add puts it back.

### 4.7 Migration

1. Bump `settingsVersion` from **64** to **65** (`Commons/Settings.qml:51`).
2. In `migrateRawSettings(raw)`, add an idempotent step guarded by `raw.dashboard && !raw.dashboard.overview`.
3. Seed `overview` from the default JSON shape.
4. Map legacy `dashboard.cards` toggles:
   - `shortcuts-card` enabled → keep `quick-settings`.
   - `weather-card` enabled → add `weather`.
   - `media-sysmon-card` enabled → keep `media`.
   - `profile-card` / `audio-card` / `brightness-card` have no exact grid equivalent in phase 1; fold them into `user` / `system-monitor` or leave them as legacy-only until those cards land.
5. Keep `dashboard.cards` in the schema for now because OSD reads it (`Modules/OSD/OSD.qml:187-225`). Update OSD to read `overview.cards` only after the new grid is stable.
6. Update `Assets/settings-default.json`.
7. Regenerate `Assets/settings-search-index.json` with `python3 Scripts/dev/build-settings-search-index.py` (inside `nix develop` if host Python is unavailable).

Because the typed adapter drops undeclared keys, the migration must copy values explicitly into declared adapter properties, following the existing pattern at `Commons/Settings.qml:1213-1234`.

### 4.8 Settings UI

- Repurpose `Modules/Panels/Settings/Tabs/Dashboard/CardsSubTab.qml` to edit `dashboard.overview.cards` (keep the filename to avoid changing `DashboardTab.qml:152-155` imports).
- Add grid controls to `AppearanceSubTab.qml`:
  - “Overview columns” (`3-8`)
  - “Overview rows” (`3-8`)
  - “Reset overview layout”
- Add I18n keys to `Commons/I18n.qml` for new labels/tooltips.
- Descriptions should mention that cards are edited from the dashboard itself (three-dot menu → Edit), matching Dux’s discoverability flow.

### 4.9 Keyboard and Vim navigation

Extend `DashboardPanel` forwarding (`Modules/Panels/Dashboard/DashboardPanel.qml:195-238`) so `Home` routes to `DashboardOverviewPage`:

- `Left/Right/Up/Down` → `grid.moveCardFocus(direction)`
- `Tab/Shift+Tab` → `grid.cycleFocus(backwards)`
- `Enter/Return` → activate focused card’s `focusTarget`
- `Esc` → dismiss edit chrome/sheets first, then `DashboardPanel.close()`
- `h/j/k/l` → map to left/down/up/right when the shell’s Vim normal mode is active

Follow `Plans/VIM.md`: focus and selection remain separate; text entry inside a card switches to Insert mode and stops grid key handling.

### 4.10 Edit mode UX

Mirror the useful parts of Dux without importing its widget library:

- Three-dot menu on the Overview page: **Edit**, **Reset layout**, **Clear all**.
- While editing:
  - each slot shows drag handle, resize handle, options (if any), remove;
  - hovering shows `WxH` preview;
  - an empty cell or “Add widget” menu lists addable cards;
  - resizing calls `fitResize()` so the board never exceeds `rows`;
  - adding calls `fitNewCard()` and shrinks or rejects if there is no room;
- Commit on drag/resize end:
  - write `Settings.data.dashboard.overview.cards`;
  - call `Settings.saveImmediate()`;
  - exit resize preview;
  - restore focus to the moved/resized card.

Use `NIconButton`, `NContextMenu`, `NText`, and existing `Style` states. Do not introduce raw QtQuick Controls.

## 5. Implementation phases

### Phase 0 — baseline

- Record current dashboard screenshots at default and resized panel sizes.
- Confirm settings version and backup `~/.config/mordial/settings.json` manually if desired.
- No code changes.

### Phase 1 — logic and schema

- Add `Helpers/DashboardGridLayout.js`.
- Add `Scripts/dev/test-dashboard-grid.mjs` and run with `node --test`.
- Add `dashboard.overview` to `Commons/Settings.qml`, `Assets/settings-default.json`.
- Bump version and add migration.
- Add `DashboardGridMetrics.qml` and `DashboardOverviewRegistry.qml`.

### Phase 2 — static grid render

- Add `DashboardCard.qml`, `DashboardCardSlot.qml`, `DashboardCardGrid.qml`, `DashboardOverviewPage.qml`.
- Replace the hardcoded Home `GridLayout` in `DashboardPanel.qml:279-345` with `DashboardOverviewPage`.
- Add the four default card wrappers.
- Verify no panel resize feedback loop: fixed panel size must remain authoritative.

### Phase 3 — edit mode

- Add `DashEditChrome.qml`.
- Implement drag/resize/add/remove/reset/clear.
- Persist through `DashboardOverviewRegistry`.
- Add settings UI controls.

### Phase 4 — keyboard and polish

- Wire `DashboardPanel` key forwarding to the grid.
- Implement focus ring, `live` gating, RTL handling, and sheet dismissal order.
- Add I18n strings.
- Update OSD card checks if the new IDs are stable.

### Phase 5 — validation

- Run formatter and hooks:

```bash
./Scripts/dev/qmlfmt.sh
python3 Scripts/dev/build-settings-search-index.py
git add -A && lefthook run pre-commit
```

- Ask the user to load-test the shell with:

```bash
QS_CONFIG_PATH=~/.config/quickshell/mordial-shell mordial-shell
```

## 6. Risks and mitigations

| Risk                                       | Mitigation                                                                                                                               |
| ------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------- |
| Grid fights fixed panel size for space     | Keep `panelWidth`/`panelHeight` authoritative; compute `rowUnit` from available height; never let card `implicitWidth` resize the panel. |
| Legacy `dashboard.cards` still used by OSD | Keep it in schema through phase 1; migrate user intent into `overview.cards`; switch OSD only after stable.                              |
| Hot reload during migration                | Bump version once; migration guarded by absence of `raw.dashboard.overview`; test reload twice.                                          |
| Expensive cards always active              | Bind `live` to page visibility in every slot; loaders for sheets only `active` when shown.                                               |
| Drag/resize geometry drifts with DPI       | Keep cell math integer-based; convert with `Style.uiScaleRatio` only at pixel boundaries.                                                |
| RTL layouts                                | Use `LayoutMirroring.enabled: I18n.isRtl` and pass `mirror` into `packCards`; flip `cellAt()` x-coordinate.                              |
| Licensing                                  | Dux is MIT; add attribution comment in `DashboardGridLayout.js` and mention in `CREDITS.md`.                                             |
| Scope creep into plugins                   | Registry shape allows `plugin:` ids later, but phase 1 registry is built-ins only.                                                       |

## 7. Manual verification checklist

For the implementer/user to confirm after the change:

- [ ] Dashboard opens from the bar widget, right-click on bar, and `qs ipc call dashboard toggle`.
- [ ] Home page shows the default six-column overview with media, calendar, quick settings, and notifications in sensible proportions.
- [ ] Changing “Panel width” / “Panel height” resizes the panel without cards overlapping or growing the panel back.
- [ ] Cards fill their grid cells; no dead gap at the bottom for the default 5-row layout.
- [ ] Three-dot menu → Edit shows move/resize/options/remove handles.
- [ ] Dragging a card snaps to cells and does not overlap another card.
- [ ] Resizing a card clamps to registry min/max and stops at the row budget.
- [ ] Add widget inserts a card into free space or is rejected with no layout corruption.
- [ ] Remove + Add restores the same card type with default size.
- [ ] Reset layout restores the four default cards.
- [ ] Layout survives shell hot reload and a full restart.
- [ ] Arrow keys and `h/j/k/l` move focus between cards; `Enter` activates; `Esc` exits edit mode then closes the panel.
- [ ] Tab cycles through interactive cards and skips non-interactive cards.
- [ ] Clicking wallpaper/agents-chat cards still opens the correct sidebar page.
- [ ] Weather card is unavailable/hidden when weather is disabled.
- [ ] OSD suppression still works when the media/audio card is present.
- [ ] `./Scripts/dev/qmlfmt.sh` produces no further changes.
- [ ] `python3 Scripts/dev/build-settings-search-index.py` leaves a clean diff.
- [ ] `git add -A && lefthook run pre-commit` passes.
- [ ] User load-test reports no QML errors in `MORDIAL_DEBUG=1`.

## 8. Open questions to confirm during implementation

1. Should phase 2 make panel size derive from grid columns/rows (Dux-style), or remain fixed forever?
2. Should quick settings become individual cards in the first release, or stay one resizable card?
3. Which optional cards are must-have for the first release: user, system monitor, battery, clock, weather?
4. Should card clicks open Mordial sidebar pages, or should each card become a full tab like Dux?
5. Should per-card options be implemented now, or only after layout editing is stable?

Plan assumes: fixed panel size, one quick-settings card, built-ins only, clicking cards activates their content/page, and options deferred where possible.
