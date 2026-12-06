# Tool version history

## AUTOSAR Code Mappings

### 1.3.5 - 2026-12-06

- Read the Code Mappings CSV exactly like the legacy SwAddrMethod CSV: both stop on
  any import error, not only on extra columns. Both use one tested loader.
- Code Mappings reader errors change: non-text input now raises
  `MATLAB:readAutosarCodeMappingRules:invalidType`, and the ConfigFile message says
  "existing .csv file".

### 1.3.4 - 2026-12-04

- Show the Ready message when the GUI opens instead of "Inputs changed".
- Put an AI agent contract first in each help block.

### 1.3.3 - 2026-10-28

- Clear runnable internal-data methods before disabling grouping, preventing
  D1/D2 readback failures. Support clearing latent values with grouping off
  and restoring them on rollback without changing the final grouping mode.
- Omit inactive runnable internal-data methods from exports so CSV round-trips
  retain the model's stored settings while grouping is disabled.

### 1.3.2 - 2026-10-28

- Accept `Calprm` SwAddrMethods for `ConstantMemory` parameters in CLI/GUI and
  the legacy CSV API, preserving the memory role and parameter qualifiers.
  Continue rejecting incompatible code and variable sections.

### 1.3.1 - 2026-10-28

- List changes before ignored/unconfigured and unchanged rows in CLI/GUI
  reports, including the legacy SwAddrMethod API. Keep Apply targets and
  preview freshness checks independent of display order.

### 1.3.0 - 2026-10-27

- Use one property-based CSV for Code Mapping and SwAddrMethod rules; retain
  support for existing three-column SwAddrMethod files.
- Support optional `type?:` selectors for mapping types absent from a model.
- Read rate-based Data Transfers by full Rate Transition path and apply only
  changed data attributes when a mapping role stays the same.
- Omit inactive NvBlockNeeds fields from exports and ignore them in older CSVs
  when NeedsNVRAMAccess is false, including Auto-to-PIM remapping.
- Return focus to the AUTOSAR mapping GUI after file selection dialogs close
  on MATLAB R2024a.

### 1.2.0 - 2026-10-26

- Share calibration naming regexp across models through a separate JSON config,
  with include/exclude patterns, case control, role preservation and model CSV
  overrides. Select matching parameter names with `calibration:*`.
- Add a simple GUI for model/config selection, CSV export, preview and apply.
  Use the same backend as CLI and reject changes to model/config inputs after
  preview. Changes remain in memory until explicitly saved.

### 1.1.0 - 2026-10-26

- Export and configure property rules for every AUTOSAR Classic Code Mappings
  category exposed by the supported mapping API, including implicit/explicit,
  queued, E2E, mode-switch, client/server and inter-runnable mappings.
- Manage memory roles, model parameter arguments, calibration and NVRAM
  attributes, signal/store registration, internal-data packaging and E2E defaults.
- Apply coupled settings together, verify configured mappings, and restore full
  readable settings on failure. Keep the original SwAddrMethod CSV API available.

### 1.0.0 - 2026-10-26

- Manage one SwAddrMethod per AUTOSAR mapping type and model through CSV rules.
- Preview or apply runnable, runnable internal data, parameter, signal, state,
  and data-store mappings while preserving their types and other properties.
- Validate rules and method section types before changes; verify applied values
  and attempt rollback on failure. Model saving remains explicit.

## Interface tools

### 2.3.0 - 2026-12-06

- Match Excel headers the same way in the parameter export, the interface sync and
  the GUI sheet list: case and every character except letters and digits are ignored,
  so more spellings match, such as `Data.Type` or `Data/Type`. `Status Old` is still
  not `Status`.
- Non-ASCII letters are dropped from header names in the sync and the GUI sheet
  list, as the parameter export already did.
- A second Status-like header such as `Status*` now stops with the "multiple Status
  headers" error.
- Pick the first matching alias (`DataType` before `DataType(Element)`) instead of
  the left-most column.

### 2.2.0 - 2026-12-02

- List Excel elements that were not added, with the Status that blocked them, and
  show the Excel sheet and row of every change (`summary.Skipped`, `summary.Sources`).
- Keep ticks on unchanged rows after a sheet change, Reload or repeated Preview.
- Say that changes were saved when only the table refresh fails after Apply.
- Add Reload and sheet search, enlarge the table, fold the log, disable unusable
  buttons, and show workbook errors below the path.
- Report correct Excel row numbers when a sheet starts with blank rows.
- Read only the selected model sheets for GUI interface Preview and Apply.
- The `AllSheets` page request is gone; send `Sheets` with the names instead.

### 2.1.0 - 2026-12-02

- Replace the window with an offline HTML page, `interface_tools_gui.html`. Copy it
  with the other bundle files. Old control tags are gone; automate the `InterfaceView`
  component instead.
- Show workbook text as plain text and reject malformed or outdated page requests.

### 2.0.0 - 2026-12-02

- **Breaking:** sync calls without an explicit mode now preview. Pass `"apply"`
  (or `opts.Mode = 'apply'`) to edit the SLDD. A misspelled mode no longer edits it.
- **Breaking:** generation fails with `InterfaceTools:NoParameters` and keeps the
  old file when nothing can be exported. The output must be a `.m` file.
- **Breaking:** skip decimal commas (`1,5`), complex values, and the names
  `Simulink` and `sprintf`. Replace decimal commas with points in Excel.
- Generated files no longer contain the source folder or a timestamp.
- Prevent line breaks in sheet names from becoming code in the generated file.
- Roll back additions whose named type is missing; report a failed rollback.
- GUI: confirm Apply, filter and search changes, color actions, flag auto-detected
  SLDDs and unreadable sheets, report skipped values, and refuse shadowed backends.
- `generate_simulink_parameters` returns optional export and warning counts.

### 1.10.2 - 2026-10-26

- Generate correct numeric values and preserve multiline descriptions; keep the
  previous parameter file if generation fails.
- Detect sheets beyond column AZ and sync exactly the selected sheets.
- Keep the GUI open during an operation so closing cannot interrupt its controls.
- Use neutral interface window titles and configurable project defaults.

### 1.10.1 - 2026-10-20

- Keep Select all changes and Clear changes at the left above the differences
  table with explicit positions and fixed widths, including in narrow windows.
- Enable the resize callback so the differences table uses available window height.

### 1.10.0 - 2026-10-20

- Apply checked DataType, dimensions, Unit, and Description differences in both
  CLI and GUI, including plans containing only property changes. Leave unchecked
  and unspecified fields intact; keep referenced interfaces read-only.
- Preserve shared type definitions by copying named types into an element-specific
  ValueType when changing one element. Show property update counts in the log.
- Reject conflicting Unit/Description values for compared elements across sheets.

### 1.9.1 - 2026-10-20

- Keep the differences table usable on short windows with a minimum height and
  scrolling for overflowing panels.
- Ignore Excel buses matching Service/Physical Interfaces during comparison and
  Apply, so they cannot block valid element changes.
- Ignore conflicting rows outside the selected bus scope while retaining
  cross-sheet validation for compared buses.

### 1.9.0 - 2026-10-20

- Show element definitions in ADD/REMOVE rows, including Excel values, missing
  SLDD elements, removal Status, and current SLDD metadata.
- Stream detailed backend progress and warnings into a larger Activity log,
  retain all session messages, and add Follow latest with pause/resume.
- Enlarge the model selector across the wider SLDD panel and move sheet
  selection buttons below the list.

### 1.8.0 - 2026-10-20

- Propose deletions only for Excel rows explicitly marked `Status=remove`;
  keep elements absent from Excel or without that status. Matching ignores
  case and surrounding spaces; remove rows never generate additions.
- Require a fresh preview when remove Status changes, and stop on conflicting
  remove/keep rows for the same element across sheets.

### 1.7.0 - 2026-10-20

- Tick individual local element additions/removals in the preview table, select
  all or clear them, then apply only those changes. Property differences and
  referenced interfaces remain report-only.
- Compare only buses named in selected Excel sheets; ignore other SLDD buses.
- Refresh the table after Apply and reject stale previews if compared data
  changes. CLI options support the same selection and preview validation.

### 1.6.0 - 2026-10-20

- Compare Excel directly with every Architectural Data Data Interface, including
  references, nested/typed elements, and an inventory of empty interfaces.
- Remove the external exporter and intermediate Excel dependency from CLI and GUI;
  retain legacy calls/configs without touching their export paths.
- Include SLDD-only elements in all-sheet comparisons, retaining buses outside
  selected sheets and keeping referenced interfaces report-only.
- Protect unsaved dictionary edits during Preview/Apply and discard partial sync
  changes if an addition fails.

### 1.5.0 - 2026-10-19

- Separate Parameter M-file and SLDD panels; remove the combined action.
- Configure default workbook, project, and output paths through JSON.
- Preview every `bus.element` addition, removal, and property difference in a
  scrollable table, with XLSX/SLDD values and a complete backend report.
- Continue the imported sync tool's `1.4.1` version; the three M-files now share
  the interface bundle version. Property differences remain report-only.

## Bus element signal naming

### 2.1.0 - 2026-12-04

- Add a logical `changed` field to each report row, including trace-path
  propagation changes.
- Enable GUI Apply only after a Preview whose report has a changed row; a settings
  change or Apply itself requires a new Preview.
- Put an AI agent contract first in each help block.

### 2.0.3 - 2026-10-28

- List naming and propagation changes first in CLI/GUI reports, with skipped
  items next and unchanged items last. Preserve order within each group.

### 2.0.2 - 2026-10-26

- Skip Function Element Call / Function Element blocks without data ports in
  CLI and GUI; continue naming Function Caller data outputs without changing
  function prototypes or function element definitions.
- Stop Out Bus Element tracing at Signal Conversion/Signal Copy and Signal
  Specification outputs, and preserve first In Bus Element propagation settings.

### 2.0.1 - 2026-10-26

- Follow Simulink's resolved Goto visibility in CLI and GUI, preventing changes
  to unrelated signals with the same tag in other subsystems.

### 2.0.0 - 2026-10-19

- Remove name-prefix and leaf-element naming from CLI and GUI; always derive
  names from the complete Element path. Reject active legacy options explicitly;
  empty prefix and false leaf-name values remain accepted.
- Fix Show propagated labels by configuring the source output port rather than
  the signal line handle. Preview remains read-only.
- Compact the GUI to subsystem scope, overwrite, and propagated-label options.

### 1.1.0 - 2026-10-19

- Add an optional GUI with current-system selection, prefix and common naming
  options, Preview/Apply actions, and a complete results table.
- Preview leaves the model unchanged; Apply edits in memory without saving.
  The existing single-file CLI and its defaults remain compatible.

### 1.0.0 - 2026-10-19

- Establish the first tracked version of the existing tool: name signals from
  bus-element ports, trace upstream sources, and display propagated names.

## Forbidden block checker

### 1.0.1 - 2026-10-26

- Stop incomplete referenced-model checks instead of returning a passing result.
- Report single violations consistently with multiple-violation reports.

### 1.0.0 - 2026-10-19

- Establish the first tracked version of the existing JSON-configured checker:
  check models and references, report warnings, and stop on active violations.

## Quick simulation setup

### 1.0.2 - 2026-12-06

- State in the help and the load message that `report.loaded.baseVars` lists the new
  base-workspace variables a script created; variables it overwrote are not listed.

### 1.0.1 - 2026-10-26

- Resolve and verify SLDD files outside the MATLAB path, adding their folder to
  the session path and reporting the resolved dictionary path.
- Leave the model unlinked and restore the session path when linking fails.

### 1.0.0 - 2026-10-19

- Establish the first tracked version of the existing setup tool: create a model,
  load MAT/M-file inputs, link an SLDD, and reuse a workspace configuration.
