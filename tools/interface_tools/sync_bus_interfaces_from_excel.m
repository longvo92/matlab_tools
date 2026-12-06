function summary = sync_bus_interfaces_from_excel(xlsxFile, slddFile, selectedSheets, modeOrLegacyExport, mode)
%SYNC_BUS_INTERFACES_FROM_EXCEL Compare Excel with SLDD Data Interfaces directly.
% Version: 2.3.0 (Interface tools bundle).
%
% AI agent contract:
%   Use when: Data Interfaces (bus elements) in an SLDD must follow an Excel
%     interface workbook. Not for Design Data buses or Service Interfaces.
%   Steps: preview with struct('Mode','preview','IncludeSharedSheets',false);
%     show summary.Changes(summary.Selectable, :) and summary.Skipped to the
%     user; apply only approved rows via SelectedChanges plus
%     ExpectedSnapshot=preview.Snapshot. Apply SAVES the SLDD to disk.
%   Output: Changes (Action ADD/REMOVE/PROPERTY_DIFF), Selectable, Sources,
%     Skipped, ToAdd, ToRemove, MetadataMismatch; after apply also Added,
%     Removed, Updated and Saved.
%   Errors (InterfaceTools:*): Selection, SourceConflict,
%     AmbiguousElementStatus (fix Excel), DirtyDictionary (save or discard
%     SLDD edits first), StalePreview (re-run preview), MissingInterface,
%     PropertyUpdate.
%
% Requires MATLAB/Simulink R2024a+. Reads ARCHITECTURAL DATA Data Interfaces.
% Returns summary.Changes: complete Action/Interface/Property/SourceValue/TargetValue table.
% summary.Interfaces inventories Data Interfaces in the selected Excel buses only.
% summary.Selectable marks editable element/property rows in summary.Changes.
% summary.Sources lists the Excel sheet:row behind each row of summary.Changes.
% summary.Skipped lists Excel elements absent from the SLDD that Status does not allow adding.
% ADD/REMOVE rows include the element definition and missing/removal status.
% Standalone backend; no exporter or intermediate workbook is needed.
%
%   sync_bus_interfaces_from_excel(sourceXlsx, slddFile)
%   sync_bus_interfaces_from_excel(sourceXlsx, slddFile, "HVBat")
%   sync_bus_interfaces_from_excel(sourceXlsx, slddFile, ["HVBat","LVS"])
%   summary = sync_bus_interfaces_from_excel(sourceXlsx, slddFile, "all", "preview")
%   sync_bus_interfaces_from_excel(sourceXlsx, slddFile, "HVBat", "apply")
%   opts = struct('Mode', 'apply', 'SelectedChanges', preview.Changes(rows, :), ...
%       'ExpectedSnapshot', {preview.Snapshot});
%   summary = sync_bus_interfaces_from_excel(sourceXlsx, slddFile, "all", opts)
% Every call form defaults to preview; only an explicit "apply" edits the SLDD.
% SelectedChanges is an Action/Interface table;
% include Property when selecting PROPERTY_DIFF rows to identify each field;
% an empty selection applies nothing. Omit it to retain legacy apply-all behavior.
% ExpectedSnapshot rejects changes to compared data since Preview.
% Set opts.IncludeSharedSheets to false to read only the selected sheets.
% In that mode, a cell array of sheet names is literal (including {'all'}).
% opts.LogFcn is an optional @(message) callback for live progress messages.
% Legacy (source, sldd, sheets, exportXlsx, mode) calls remain accepted;
% the export path is ignored and never read, written, or deleted.
%
% Reads Bus, Element, Status, DataType, Dim, Unit, Description from the source XLSX,
% and matching Data Interfaces from the specified SLDD and its references.
% Service/Physical Interfaces and Design Data buses are excluded.
% Compares in memory, then saves only successfully applied element changes.
%
% NOTES / SAFETY:
%   - Missing elements are added only when an Excel row has exactly Status=Accept.
%     Multiple Status headers for a compared bus stop comparison.
%   - Only Status=remove (case-insensitive, trimmed) proposes a deletion.
%     Missing/blank/other Status values never authorize removal. Elements
%     absent from Excel are kept. Remove rows never propose additions.
%   - Conflicting remove/keep rows for a compared Bus.Element abort comparison.
%     Conflicts in buses outside the selected scope are ignored.
%   - A selected sheet identifies the affected buses. By default, expected
%     elements for those buses are collected from all source sheets for
%     shared-element validation. IncludeSharedSheets=false limits source
%     rows and validation to the selected sheets.
%   - Buses absent from the selected sheets are NEVER deleted/changed.
%     Buses not named in Excel are ignored, including in all-sheet mode.
%   - Empty Data Interfaces are inventoried but never removed.
%   - Referenced SLDD interfaces are NEVER changed by this function.
%   - Apply updates selected DataType/Dim/Unit/Description differences from Excel.
%     Blank source fields remain unspecified. Named/shared types are copied to
%     an element-specific ValueType so other uses and references remain intact.
%   - "preview" never edits or saves the dictionary.
%   - Apply refuses dictionaries with unsaved changes, protecting user edits.
%
% MathWorks references (API available since R2023b):
%   https://www.mathworks.com/help/simulink/slref/adddatainterface.html
%   https://www.mathworks.com/help/simulink/slref/removeinterface.html
%   https://www.mathworks.com/help/simulink/slref/datainterface.simulink.dictionary.archdata.removeelement.html
%   https://www.mathworks.com/help/simulink/slref/simulink.dictionary.archdata.dataelement.html
%
    if nargin < 3 || isempty(selectedSheets), selectedSheets = "all"; end
    if nargin < 4, modeOrLegacyExport = ""; end
    if nargin < 5 || isempty(mode), mode = "preview"; end
    opts = struct();
    if isstruct(modeOrLegacyExport)
        opts = modeOrLegacyExport;
        validateattributes(opts, {'struct'}, {'scalar'});
        mode = 'preview';
        if isfield(opts, 'Mode'), mode = opts.Mode; end
    elseif nargin < 5 && isscalar(string(modeOrLegacyExport)) && ...
            ismember(lower(string(modeOrLegacyExport)), ["apply", "preview"])
        mode = modeOrLegacyExport;
    end

    if isfield(opts, 'LogFcn') && ~isempty(opts.LogFcn)
        validateattributes(opts.LogFcn, {'function_handle'}, {'scalar'});
    end
    includeSharedSheets = true;
    if isfield(opts, 'IncludeSharedSheets')
        validateattributes(opts.IncludeSharedSheets, {'logical'}, {'scalar'});
        includeSharedSheets = opts.IncludeSharedSheets;
    end
    logMessage = @(varargin) local_log(opts, varargin{:});
    mode = lower(strtrim(string(mode)));
    if ~isscalar(mode) || ~ismember(mode, ["apply", "preview"])
        error('mode must be "apply" or "preview".');
    end

    % Helps detect an older copy of this tool earlier on MATLAB's path.
    logMessage('[TOOL] sync_bus_interfaces_from_excel v2.3.0\n');
    logMessage('[TOOL PATH] %s.m\n', mfilename('fullpath'));

    xlsxFile = existingFullPath(xlsxFile, 'Source XLSX');
    slddFile = existingFullPath(slddFile, 'SLDD');

    sourceSheets = cellstr(sheetnames(xlsxFile));
    targetSheets = resolveSheets(selectedSheets, sourceSheets, includeSharedSheets || ~iscell(selectedSheets));
    readSheets = targetSheets;
    if includeSharedSheets, readSheets = sourceSheets; end

    % Collect scope before validating shared rows, regardless of sheet order.
    [sourceRows, selectedBuses] = readSourceWorkbook(xlsxFile, readSheets, targetSheets, ...
        numel(targetSheets) == numel(sourceSheets), logMessage);

    summary = struct('Sheets', numel(targetSheets), 'Buses', numel(keys(selectedBuses)), ...
        'Compared', 0, 'ToAdd', 0, 'ToRemove', 0, 'MetadataMismatch', 0, ...
        'Added', 0, 'Removed', 0, 'NewInterfaces', 0, 'ReferencedSkipped', 0, ...
        'OutOfScope', 0, 'SelectedAdd', 0, 'SelectedRemove', 0, ...
        'SelectedUpdate', 0, 'Updated', 0, 'Saved', false);
    summary.Changes = cell2table(cell(0, 5), 'VariableNames', ...
        {'Action', 'Interface', 'Property', 'SourceValue', 'TargetValue'});

    summary.Sources = cell(0, 1);
    summary.Skipped = cell2table(cell(0, 3), 'VariableNames', {'Interface', 'Reason', 'Source'});

    logMessage('[SOURCE] %s\n', xlsxFile);
    logMessage('[SHEETS] %s\n', strjoin(targetSheets, ', '));

    wasOpen = any(strcmpi(Simulink.data.dictionary.getOpenDictionaryPaths(), slddFile));
    logMessage('[OPEN SLDD] %s\n', slddFile);
    archData = Simulink.dictionary.archdata.open(slddFile);
    cleanup = onCleanup(@() local_closeDictionary(archData, wasOpen));
    [actual, summary.Interfaces, scope] = local_readDataInterfaces(archData, selectedBuses, logMessage);
    logMessage('[SLDD] %s: %d Data Interfaces, %d elements\n', ...
        slddFile, height(summary.Interfaces), actual.Count);
    summary.OutOfScope = summary.Buses - scope.Count;
    summary.Buses = scope.Count;
    expected = local_mergeSourceRows(sourceRows, scope);
    [addKeys, removeKeys, metadataDiff, compared, changes] = compareInterfaces(expected, actual, scope);
    summary.Changes = cell2table(changes, 'VariableNames', summary.Changes.Properties.VariableNames);
    summary.Changes = sortrows(summary.Changes, {'Action', 'Interface', 'Property'});
    summary.Sources = cell(height(summary.Changes), 1);
    for i = 1:height(summary.Changes)
        parts = split(summary.Changes.Interface{i}, '.');
        row = expected(pairKey(parts{1}, parts{2}));
        summary.Sources{i} = strjoin(row.sources, ', ');
    end
    summary.Skipped = local_skippedRows(expected, actual, scope);
    summary.Compared = compared;
    summary.ToAdd = numel(addKeys);
    summary.ToRemove = numel(removeKeys);
    summary.MetadataMismatch = numel(metadataDiff);
    referenced = summary.Interfaces.Name(summary.Interfaces.Referenced);
    summary.Selectable = ismember(string(summary.Changes.Action), ["ADD", "REMOVE", "PROPERTY_DIFF"]);
    for i = 1:height(summary.Changes)
        bus = extractBefore(string(summary.Changes.Interface{i}), '.');
        summary.Selectable(i) = summary.Selectable(i) && ~ismember(char(bus), referenced);
    end
    summary.Snapshot = local_createSnapshot(expected, actual, scope);
    if isfield(opts, 'ExpectedSnapshot') && ~isequaln(opts.ExpectedSnapshot, summary.Snapshot)
        error('InterfaceTools:StalePreview', 'Compared Excel or SLDD data changed. Run Preview again.');
    end

    logMessage('[COMPARE] %d entries in selected buses; ADD=%d, REMOVE=%d, PROPERTY_DIFF=%d\n', ...
        compared, summary.ToAdd, summary.ToRemove, summary.MetadataMismatch);
    printChanges('ADD', addKeys, expected, inf, logMessage);
    printChanges('REMOVE', removeKeys, actual, inf, logMessage);
    for i = 1:numel(metadataDiff)
        logMessage('  [PROPERTY_DIFF] %s\n', metadataDiff{i});
    end

    for i = 1:height(summary.Skipped)
        logMessage('  [NOT ADDED] %s (%s): %s\n', summary.Skipped.Interface{i}, ...
            summary.Skipped.Source{i}, summary.Skipped.Reason{i});
    end

    propertyChanges = summary.Changes(strcmp(summary.Changes.Action, 'PROPERTY_DIFF'), :);
    if isempty(summary.Changes)
        logMessage('[UNCHANGED] No element or property differences. SLDD untouched.\n');
        return;
    end
    if mode == "preview"
        logMessage('[PREVIEW] Differences found, but SLDD was NOT modified.\n');
        return;
    end

    if isfield(opts, 'SelectedChanges')
        [addKeys, removeKeys, propertyChanges] = local_selectChanges( ...
            opts.SelectedChanges, summary.Changes, summary.Selectable);
    end
    summary.SelectedAdd = numel(addKeys);
    summary.SelectedRemove = numel(removeKeys);
    summary.SelectedUpdate = height(propertyChanges);
    if isempty(addKeys) && isempty(removeKeys) && isempty(propertyChanges)
        logMessage('[UNCHANGED] No changes selected.\n');
        return;
    end
    checked = containers.Map('KeyType', 'char', 'ValueType', 'logical');
    local_requireCleanDictionary(slddFile, checked);

    % Validate all pending additions before mutating Architectural Data.
    for i = 1:numel(addKeys)
        rec = expected(addKeys{i});
        if isempty(rec.dataType)
            error('Missing DataType for %s.%s (%s). Aborted.', ...
                rec.bus, rec.element, rec.origin);
        end
        formatDimensionsForDataElement(rec.dimensions);
    end
    for i = 1:height(propertyChanges)
        if strcmp(propertyChanges.Property{i}, 'dimensions')
            formatDimensionsForDataElement(propertyChanges.SourceValue{i});
        end
    end

    try
        [summary.Added, summary.Removed, summary.NewInterfaces, ...
            summary.ReferencedSkipped] = applyDifferences(archData, ...
            expected, addKeys, removeKeys, logMessage);
        [summary.Updated, skippedProperties] = local_applyProperties(archData, ...
            actual, propertyChanges, logMessage);
        summary.ReferencedSkipped = summary.ReferencedSkipped + skippedProperties;

        if summary.Added > 0 || summary.Removed > 0 || summary.Updated > 0
            save(archData);
            summary.Saved = true;
            logMessage('[SAVED] Architectural Data -> %s\n', slddFile);
        else
            logMessage('[UNCHANGED] No editable differences in target SLDD.\n');
        end
    catch ME
        % Do not save a partially modified dictionary on failure.
        try
            discardChanges(archData);
        catch cause
            problem = MException('InterfaceTools:RollbackFailed', ...
                'Apply failed (%s) and unsaved edits could not be discarded. Close %s without saving.', ...
                ME.message, slddFile);
            throw(addCause(addCause(problem, ME), cause));
        end
        rethrow(ME);
    end
    logMessage('[DONE] Added=%d, Removed=%d, UpdatedProperties=%d, NewInterfaces=%d, ReferencedSkipped=%d\n', ...
        summary.Added, summary.Removed, summary.Updated, summary.NewInterfaces, ...
        summary.ReferencedSkipped);
end

function local_closeDictionary(archData, wasOpen)
    if ~wasOpen, close(archData); end
end

function local_requireCleanDictionary(file, checked)
% Native save/discard includes references: protect pending edits in all of them.
    dictionary = Simulink.data.dictionary.open(file);
    if isKey(checked, dictionary.filepath), return; end
    checked(dictionary.filepath) = true;
    if dictionary.HasUnsavedChanges
        error('InterfaceTools:DirtyDictionary', ...
            'SLDD has unsaved changes: %s. Save or discard them before applying interface changes.', ...
            dictionary.filepath);
    end
    references = dictionary.DataSources;
    for i = 1:numel(references)
        local_requireCleanDictionary(references{i}, checked);
    end
end

function [records, selectedBuses] = readSourceWorkbook(file, sheets, selectedSheets, allSelected, logMessage)
    records = {};
    selectedBuses = containers.Map('KeyType', 'char', 'ValueType', 'logical');

    for i = 1:numel(sheets)
        sheet = sheets{i};
        logMessage('[READ XLSX] %d/%d: %s\n', i, numel(sheets), sheet);
        % Start at column A so the detected Status index is a worksheet column.
        raw = readcell(file, 'Sheet', sheet, 'Range', 'A1');
        [headerRow, cols] = detectHeaders(raw, {'Bus', 'Element'});
        selected = ismember(sheet, selectedSheets);
        if headerRow == 0
            if selected && ~allSelected
                error('Selected sheet "%s" does not contain Bus/Element columns.', sheet);
            end
            continue; % Ignore notes/metadata sheets in all-sheet mode.
        end
        ambiguousStatus = numel(cols.status) > 1;
        % Preserve Status whitespace. readcell drops leading blank rows but this
        % read keeps them, so the size difference gives the worksheet row numbers.
        column = cols.bus;
        if isscalar(cols.status), column = cols.status; end
        statusOptions = spreadsheetImportOptions('Sheet', sheet, 'NumVariables', size(raw, 2));
        statusOptions.SelectedVariableNames = statusOptions.VariableNames(column);
        statusOptions = setvaropts(statusOptions, column, 'WhitespaceRule', 'preserve');
        statusTable = readtable(file, statusOptions);
        rowOffset = height(statusTable) - size(raw, 1);
        exactStatus = repmat({''}, size(raw, 1), 1);
        if isscalar(cols.status), exactStatus = statusTable{rowOffset+1:end, 1}; end
        previousBus = '';
        for r = headerRow+1:size(raw, 1)
            bus = getText(raw, r, cols.bus);
            elem = getText(raw, r, cols.element);
            if ~isempty(bus), previousBus = bus; end
            if isempty(bus) && ~isempty(elem), bus = previousBus; end
            if isempty(bus) && isempty(elem), continue; end
            if isempty(elem), continue; end  % Bus heading, no element row.
            statusText = '';
            if isscalar(cols.status), statusText = getText(raw, r, cols.status); end
            rec = struct('bus', bus, 'element', elem, ...
                'dataType', getText(raw, r, cols.datatype), ...
                'dimensions', getText(raw, r, cols.dimensions), ...
                'unit', getText(raw, r, cols.unit), ...
                'description', getText(raw, r, cols.description), ...
                'addRequested', strcmp(exactStatus{r}, 'Accept') && strcmp(statusText, 'Accept'), ...
                'removeRequested', strcmpi(statusText, 'remove'), ...
                'ambiguousStatus', ambiguousStatus, ...
                'status', exactStatus{r}, ...
                'origin', sprintf('%s:%d', sheet, r + rowOffset));
            rec.sources = {rec.origin};
            records{end+1} = rec; %#ok<AGROW>
            if selected, selectedBuses(bus) = true; end
        end
    end
end

function expected = local_mergeSourceRows(records, scope)
% Validate rows from the sheets read for buses in scope.
    expected = containers.Map('KeyType', 'char', 'ValueType', 'any');
    for i = 1:numel(records)
        rec = records{i};
        bus = rec.bus;
        elem = rec.element;
        if ~isKey(scope, bus), continue; end
        if rec.ambiguousStatus
            error('InterfaceTools:AmbiguousElementStatus', ...
                'Source %s has multiple Status headers. Keep one Status column and retry.', rec.origin);
        end
        if ~isvarname(bus) || ~isvarname(elem)
            error('Invalid Bus/Element in source %s: %s / %s', rec.origin, bus, elem);
        end
        k = pairKey(bus, elem);
        if isKey(expected, k)
            other = expected(k);
            if other.removeRequested ~= rec.removeRequested
                error('InterfaceTools:SourceConflict', ...
                    'Conflicting remove/keep Status for %s.%s in %s and %s.', ...
                    bus, elem, other.origin, rec.origin);
            end
            if ~rec.removeRequested && (~strcmp(other.dataType, rec.dataType) || ...
               ~strcmp(normalDim(other.dimensions), normalDim(rec.dimensions)))
                error(['Source conflict for %s.%s in %s and %s: ' ...
                    'DataType or Dimensions differ.'], ...
                    bus, elem, other.origin, rec.origin);
            end
            other.sources{end+1} = rec.origin;
            if ~rec.removeRequested
                if isempty(strtrim(other.status)), other.status = rec.status; end
                other.addRequested = other.addRequested || rec.addRequested;
                for field = {'unit', 'description'}
                    f = field{1};
                    if ~isempty(other.(f)) && ~isempty(rec.(f)) && ~strcmp(other.(f), rec.(f))
                        error('InterfaceTools:SourceConflict', ...
                            'Conflicting %s for %s.%s in %s and %s.', f, bus, elem, other.origin, rec.origin);
                    end
                    if isempty(other.(f)), other.(f) = rec.(f); end
                end
            end
            expected(k) = other;
        else
            expected(k) = rec;
        end
    end
end

function skipped = local_skippedRows(expected, actual, scope)
% Missing elements stay out of the SLDD unless Status authorizes them: say why.
    rows = cell(0, 3);
    names = sort(keys(expected));
    for i = 1:numel(names)
        row = expected(names{i});
        if ~isKey(scope, row.bus) || isKey(actual, names{i}) || row.addRequested || row.removeRequested
            continue;
        end
        if isempty(strtrim(row.status))
            reason = 'Not added: Status is blank (needs Accept)';
        else
            reason = sprintf('Not added: Status is "%s" (needs exactly Accept)', row.status);
        end
        rows(end+1, :) = {[row.bus '.' row.element], reason, strjoin(row.sources, ', ')}; %#ok<AGROW>
    end
    skipped = cell2table(rows, 'VariableNames', {'Interface', 'Reason', 'Source'});
end

function [actual, inventory, scope] = local_readDataInterfaces(archData, scope, logMessage)
    actual = containers.Map('KeyType', 'char', 'ValueType', 'any');
    rows = cell(0, 3);
    names = sort(getInterfaceNames(archData));
    localNames = getInterfaceNames(archData, 'LookInsideDictReferences', false);
    for i = 1:numel(names)
        if ~isKey(scope, names{i}), continue; end
        interfaceObj = getInterface(archData, names{i});
        if ~isa(interfaceObj, 'Simulink.dictionary.archdata.DataInterface')
            remove(scope, names{i});
            logMessage('[SKIP] %s is not a Data Interface; excluded from comparison.\n', names{i});
            continue;
        end
        elements = interfaceObj.Elements;
        logMessage('[READ SLDD] %s: %d elements, referenced=%d\n', ...
            names{i}, numel(elements), ~ismember(names{i}, localNames));
        rows(end+1, :) = {names{i}, numel(elements), ~ismember(names{i}, localNames)}; %#ok<AGROW>
        for j = 1:numel(elements)
            rec = local_readElement(names{i}, elements(j));
            actual(pairKey(rec.bus, rec.element)) = rec;
        end
    end
    inventory = table(rows(:, 1), reshape(cell2mat(rows(:, 2)), [], 1), ...
        reshape(logical(cell2mat(rows(:, 3))), [], 1), ...
        'VariableNames', {'Name', 'ElementCount', 'Referenced'});
end

function rec = local_readElement(bus, elementObj)
    typeObj = elementObj.Type;
    if isa(typeObj, 'Simulink.dictionary.archdata.DataInterface') || ...
            isa(typeObj, 'Simulink.dictionary.archdata.StructType')
        dataType = ['Bus: ' typeObj.Name];
        unit = '';
    else
        dataType = char(typeObj.DataType);
        unit = char(typeObj.Unit);
    end
    rec = struct('bus', bus, 'element', elementObj.Name, ...
        'dataType', strtrim(dataType), ...
        'dimensions', strtrim(char(elementObj.Dimensions)), ...
        'unit', strtrim(unit), 'description', strtrim(char(elementObj.Description)), ...
        'addRequested', false, 'removeRequested', false, 'origin', bus);
end

function snapshot = local_createSnapshot(expected, actual, scope)
    snapshot = cell(0, 9);
    inventories = {expected, actual};
    for side = 1:2
        inventory = inventories{side};
        names = sort(keys(inventory));
        for i = 1:numel(names)
            row = inventory(names{i});
            if ~isKey(scope, row.bus), continue; end
            snapshot(end+1, :) = {side, row.bus, row.element, row.dataType, ...
                row.dimensions, row.unit, row.description, row.removeRequested, row.addRequested}; %#ok<AGROW>
        end
    end
end

function [addKeys, removeKeys, propertyChanges] = local_selectChanges(selected, changes, selectable)
    if ~istable(selected) || ~all(ismember({'Action', 'Interface'}, selected.Properties.VariableNames))
        error('InterfaceTools:Selection', 'SelectedChanges must be a table with Action and Interface columns.');
    end
    if ~ismember('Property', selected.Properties.VariableNames)
        if any(strcmp(string(selected.Action), 'PROPERTY_DIFF'))
            error('InterfaceTools:Selection', 'Property is required when selecting PROPERTY_DIFF rows.');
        end
        selected.Property = repmat({'element'}, height(selected), 1);
    end
    chosen = string(selected.Action) + ":" + string(selected.Interface) + ":" + string(selected.Property);
    available = string(changes.Action) + ":" + string(changes.Interface) + ":" + string(changes.Property);
    if any(~ismember(chosen, available(selectable)))
        error('InterfaceTools:Selection', 'Select only current, editable change rows. Run Preview again.');
    end
    addKeys = {};
    removeKeys = {};
    propertyChanges = changes(ismember(available, chosen) & strcmp(changes.Action, 'PROPERTY_DIFF'), :);
    for i = 1:height(changes)
        if ~ismember(available(i), chosen), continue; end
        parts = split(string(changes.Interface{i}), '.');
        key = pairKey(char(parts(1)), char(parts(2)));
        if strcmp(changes.Action{i}, 'ADD')
            addKeys{end+1} = key; %#ok<AGROW>
        elseif strcmp(changes.Action{i}, 'REMOVE')
            removeKeys{end+1} = key; %#ok<AGROW>
        end
    end
end

function [addKeys, removeKeys, differences, compared, changes] = compareInterfaces(expected, actual, scope)
    addKeys = {};
    removeKeys = {};
    differences = {};
    changes = cell(0, 5);
    compared = 0;

    sourceKeys = sort(keys(expected));
    for i = 1:numel(sourceKeys)
        k = sourceKeys{i};
        x = expected(k);
        if ~isKey(scope, x.bus), continue; end
        compared = compared + 1;
        if x.removeRequested
            if isKey(actual, k)
                removeKeys{end+1} = k; %#ok<AGROW>
                changes(end+1, :) = {'REMOVE', [x.bus '.' x.element], ...
                    'element', 'Status=remove', local_describeElement(actual(k))}; %#ok<AGROW>
            end
            continue; % Already absent: do not add or compare deletion-row metadata.
        end
        if ~isKey(actual, k)
            if ~x.addRequested, continue; end
            addKeys{end+1} = k; %#ok<AGROW>
            changes(end+1, :) = {'ADD', [x.bus '.' x.element], ...
                'element', local_describeElement(x), '<missing>'}; %#ok<AGROW>
        else
            y = actual(k);
            fields = {'dataType', 'dimensions', 'unit', 'description'};
            for j = 1:numel(fields)
                f = fields{j};
                a = x.(f);
                b = y.(f);
                if isempty(a), continue; end % Unspecified source property.
                if strcmp(f, 'dimensions')
                    a = normalDim(a);
                    b = normalDim(b);
                end
                if ~strcmp(a, b)
                    differences{end+1} = sprintf('%s.%s [%s]: XLSX="%s", SLDD="%s"', ...
                        x.bus, x.element, f, x.(f), y.(f)); %#ok<AGROW>
                    changes(end+1, :) = {'PROPERTY_DIFF', [x.bus '.' x.element], ...
                        f, x.(f), y.(f)}; %#ok<AGROW>
                end
            end
        end
    end

end

function [added, removed, newInterfaces, referencedSkipped] = applyDifferences(archData, expected, addKeys, removeKeys, logMessage)
    added = 0;
    removed = 0;
    newInterfaces = 0;
    referencedSkipped = 0;

    localNames = string(getInterfaceNames(archData, 'LookInsideDictReferences', false));
    allNames = string(getInterfaceNames(archData));
    changedBuses = {};
    for i = 1:numel(addKeys)
        row = expected(addKeys{i});
        changedBuses{end+1} = row.bus; %#ok<AGROW>
    end
    % For remove-only buses use the key to recover bus name.
    for i = 1:numel(removeKeys)
        changedBuses{end+1} = getBusFromKey(removeKeys{i}); %#ok<AGROW>
    end
    changedBuses = unique(changedBuses, 'stable');

    for b = 1:numel(changedBuses)
        bus = changedBuses{b};
        busAdd = filterKeysForBus(addKeys, bus);
        busRemove = filterKeysForBus(removeKeys, bus);
        logMessage('[APPLY] %s: %d selected additions, %d selected removals\n', ...
            bus, numel(busAdd), numel(busRemove));

        if any(strcmp(localNames, bus))
            interfaceObj = getInterface(archData, bus);
            if ~isa(interfaceObj, 'Simulink.dictionary.archdata.DataInterface')
                error('Interface "%s" is not a DataInterface; cannot sync.', bus);
            end
        elseif any(strcmp(allNames, bus))
            logMessage('[SKIP] %s belongs to a referenced SLDD; no edits.\n', bus);
            warning('Interface "%s" is defined in a referenced SLDD. Skipped.', bus);
            referencedSkipped = referencedSkipped + numel(busAdd) + numel(busRemove);
            continue;
        else
            if isempty(busAdd)
                error('InterfaceTools:MissingInterface', 'Data Interface %s disappeared during sync.', bus);
            end
            interfaceObj = addDataInterface(archData, bus);
            newInterfaces = newInterfaces + 1;
            localNames(end+1) = string(bus); %#ok<AGROW>
            allNames(end+1) = string(bus); %#ok<AGROW>
            logMessage('  [NEW INTERFACE] %s\n', bus);
        end

        for i = 1:numel(busAdd)
            row = expected(busAdd{i});
            if isempty(row.dataType)
                error('Missing DataType for %s.%s (%s). Aborted.', ...
                    row.bus, row.element, row.origin);
            end
            if any(strcmp(string({interfaceObj.Elements.Name}), row.element))
                error('Dictionary mismatch: %s.%s already exists in SLDD.', bus, row.element);
            end
            % Important: DataElement.Dimensions expects char, NOT a double.
            % Do not assign a numeric vector to elementObj.Type.Dimensions.
            dimensionsText = formatDimensionsForDataElement(row.dimensions);
            elementObj = addElement(interfaceObj, row.element);
            elementObj.Type.DataType = row.dataType;
            elementObj.Dimensions = dimensionsText;
            if ~isempty(row.unit), elementObj.Type.Unit = row.unit; end
            if ~isempty(row.description), elementObj.Description = row.description; end
            added = added + 1;
            logMessage('  [+] %s.%s\n', bus, row.element);
        end

        for i = 1:numel(busRemove)
            elemName = getElementFromKey(busRemove{i});
            if ~any(strcmp(string({interfaceObj.Elements.Name}), elemName))
                error('Dictionary mismatch: %s.%s not found in target SLDD.', bus, elemName);
            end
            removeElement(interfaceObj, elemName);
            removed = removed + 1;
            logMessage('  [-] %s.%s\n', bus, elemName);
        end
    end
    local_verifyAdditions(archData, expected, addKeys);
end

function local_verifyAdditions(archData, expected, addKeys)
% The API accepts missing named types, then cannot read the element back.
% Check after all edits: a type may refer to a bus created later in this Apply.
    for i = 1:numel(addKeys)
        row = expected(addKeys{i});
        localNames = getInterfaceNames(archData, 'LookInsideDictReferences', false);
        if ~ismember(row.bus, localNames), continue; end % Referenced: not edited.
        try
            local_readElement(row.bus, getElement(getInterface(archData, row.bus), row.element));
        catch cause
            problem = MException('InterfaceTools:InvalidType', ...
                'Cannot use DataType "%s" for %s.%s (%s). No changes were saved.', ...
                row.dataType, row.bus, row.element, row.origin);
            throw(addCause(problem, cause));
        end
    end
end

function [updated, skipped] = local_applyProperties(archData, actual, changes, logMessage)
    updated = 0;
    skipped = 0;
    localNames = getInterfaceNames(archData, 'LookInsideDictReferences', false);
    elements = unique(changes.Interface, 'stable');
    for i = 1:numel(elements)
        rows = changes(strcmp(changes.Interface, elements{i}), :);
        parts = split(elements{i}, '.');
        bus = parts{1};
        element = parts{2};
        if ~ismember(bus, localNames)
            skipped = skipped + height(rows);
            logMessage('[SKIP] %s belongs to a referenced SLDD; no property edits.\n', elements{i});
            continue;
        end
        elementObj = getElement(getInterface(archData, bus), element);
        previous = actual(pairKey(bus, element));
        local_updateElementProperties(archData, elementObj, previous, rows);
        applied = local_readElement(bus, elementObj);
        for j = 1:height(rows)
            value = rows.SourceValue{j};
            observed = applied.(rows.Property{j});
            expectedValue = value;
            if strcmp(rows.Property{j}, 'dimensions')
                observed = normalDim(observed);
                expectedValue = normalDim(expectedValue);
            end
            if ~strcmp(observed, expectedValue)
                error('InterfaceTools:PropertyUpdate', ...
                    'Could not apply %s [%s]: expected "%s", observed "%s".', ...
                    elements{i}, rows.Property{j}, value, applied.(rows.Property{j}));
            end
            updated = updated + 1;
            logMessage('  [~] %s [%s]: "%s" -> "%s"\n', elements{i}, ...
                rows.Property{j}, rows.TargetValue{j}, value);
        end
    end
end

function local_updateElementProperties(archData, elementObj, previous, changes)
% Keep named/shared type definitions intact when changing one element.
    desired = previous;
    for i = 1:height(changes)
        desired.(changes.Property{i}) = changes.SourceValue{i};
    end
    oldType = elementObj.Type;
    isAnonymous = isa(oldType, 'Simulink.dictionary.archdata.ValueType') && isempty(oldType.Name);
    namedTypes = getDataTypeNames(archData);
    needsCopy = ~isAnonymous || ismember(desired.dataType, namedTypes) || ...
        startsWith(desired.dataType, {'Bus:', 'Enum:', 'ValueType:'});
    if needsCopy
        name = matlab.lang.makeValidName([previous.bus '_' previous.element '_Type']);
        name = matlab.lang.makeUniqueStrings(name, ...
            [cellstr(namedTypes(:)); reshape(cellstr(getInterfaceNames(archData)), [], 1)], namelengthmax);
        valueType = addValueType(archData, name);
        if isa(oldType, 'Simulink.dictionary.archdata.ValueType')
            preserved = {'Minimum', 'Maximum', 'Complexity'};
            for i = 1:numel(preserved)
                valueType.(preserved{i}) = oldType.(preserved{i});
            end
        end
        valueType.DataType = desired.dataType;
        valueType.Unit = desired.unit;
        dimensions = desired.dimensions;
        if any(strcmp(changes.Property, 'dimensions'))
            dimensions = formatDimensionsForDataElement(dimensions);
        end
        valueType.Dimensions = dimensions;
        valueType.Description = desired.description;
        elementObj.Type = valueType;
    else
        for i = 1:height(changes)
            switch changes.Property{i}
                case 'dataType'
                    elementObj.Type.DataType = desired.dataType;
                case 'unit'
                    elementObj.Type.Unit = desired.unit;
                case 'dimensions'
                    elementObj.Dimensions = formatDimensionsForDataElement(desired.dimensions);
                case 'description'
                    elementObj.Description = desired.description;
            end
        end
    end
end

function list = filterKeysForBus(allKeys, bus)
    list = {};
    for i = 1:numel(allKeys)
        if strcmp(getBusFromKey(allKeys{i}), bus)
            list{end+1} = allKeys{i}; %#ok<AGROW>
        end
    end
end

function k = pairKey(bus, elem)
    k = [bus char(31) elem];
end

function bus = getBusFromKey(k)
    p = find(k == char(31), 1);
    bus = k(1:p-1);
end

function elem = getElementFromKey(k)
    p = find(k == char(31), 1);
    elem = k(p+1:end);
end

function printChanges(tag, changeKeys, inventory, limit, logMessage)
    for i = 1:min(limit, numel(changeKeys))
        x = inventory(changeKeys{i});
        logMessage('  [%s] %s.%s: %s\n', tag, x.bus, x.element, local_describeElement(x));
    end
    if numel(changeKeys) > limit
        logMessage('  ... %d more %s entries.\n', numel(changeKeys)-limit, tag);
    end
end

function [headerRow, cols] = detectHeaders(raw, required)
    headerRow = 0;
    cols = struct('bus', [], 'element', [], 'datatype', [], ...
        'dimensions', [], 'unit', [], 'description', [], 'status', []);
    for r = 1:min(40, size(raw, 1))
        headers = strings(1, size(raw, 2));
        for c = 1:size(raw, 2)
            headers(c) = normalizeHeader(getText(raw, r, c));
        end
        ok = true;
        for j = 1:numel(required)
            if ~any(headers == normalizeHeader(required{j}))
                ok = false;
                break;
            end
        end
        if ~ok, continue; end
        headerRow = r;
        cols.bus = find(headers == "bus", 1);
        cols.element = find(headers == "element", 1);
        cols.datatype = pickCol(headers, ["datatype", "datatypeelement"]);
        cols.dimensions = pickCol(headers, ["dim", "dimension", "dimensions"]);
        cols.unit = pickCol(headers, ["unit", "units"]);
        cols.description = pickCol(headers, "description");
        cols.status = find(headers == "status");
        return;
    end
end

function ix = pickCol(headers, names)
% The first alias that matches wins, so DataType outranks DataType(Element)
% whatever their column order.
    ix = [];
    for k = 1:numel(names)
        ix = find(headers == names(k), 1);
        if ~isempty(ix), return; end
    end
end

function out = normalizeHeader(in)
% Keep identical to normalizeHeader in generate_simulink_parameters.m (tested).
    out = lower(regexprep(strtrim(in), '[^a-zA-Z0-9]', ''));
end

function out = getText(raw, row, col)
% Numbers keep 15 digits here; generate_simulink_parameters keeps 17 for parameter values.
    out = '';
    if isempty(col) || row > size(raw,1) || col > size(raw,2), return; end
    value = raw{row, col};
    if isempty(value), return; end
    if ischar(value)
        out = strtrim(value);
    elseif isstring(value) && isscalar(value) && ~ismissing(value)
        out = strtrim(char(value));
    elseif isnumeric(value) && isscalar(value) && isfinite(value)
        out = strtrim(num2str(value, 15));
    end
end

function normalized = normalDim(s)
% Make '[1]', '1' and '1x1' comparable (scalar element).
    normalized = strtrim(char(string(s)));
    if isempty(normalized), return; end
    try
        d = parseDimension(normalized);
        if isequal(d, [1,1]), d = 1; end
        normalized = strtrim(sprintf('%d ', d));
    catch
        normalized = lower(regexprep(normalized, '[\[\]\s,]', ''));
    end
end

function dimensionsText = formatDimensionsForDataElement(raw)
% Architectural Data's DataElement.Dimensions needs a char vector.
% Input examples: 1, '1', '[1 1]', '1x2', '[2, 3]'.
    vec = parseDimension(raw);
    if isscalar(vec)
        dimensionsText = sprintf('%d', vec);
    else
        dimensionsText = mat2str(vec);
    end
end

function vec = parseDimension(raw)
    if isempty(raw), vec = 1; return; end
    if isempty(regexp(raw, '^[\[\]0-9,\sxX]+$', 'once'))
        error('Unsupported Dimensions: %s', raw);
    end
    nums = sscanf(regexprep(raw, '[\[\],xX]', ' '), '%f').';
    if isempty(nums) || any(nums < 1) || any(nums ~= fix(nums))
        error('Dimensions must contain positive integers: %s', raw);
    end
    vec = nums;
end

function selected = resolveSheets(requested, allSheets, allowAll)
    requested = cellstr(string(requested));
    if allowAll && numel(requested) == 1 && strcmpi(strtrim(requested{1}), 'all')
        selected = allSheets;
    else
        selected = unique(requested, 'stable');
        for i = 1:numel(selected)
            if ~any(strcmp(allSheets, selected{i}))
                error('Sheet "%s" does not exist in the source XLSX.', selected{i});
            end
        end
    end
end

function out = existingFullPath(file, label)
    file = char(string(file));
    if ~isfile(file), error('%s not found: %s', label, file); end
    [ok, info] = fileattrib(file);
    if ~ok, error('Cannot resolve path: %s', file); end
    out = info.Name;
end

function description = local_describeElement(row)
    fields = {'dataType', 'dimensions', 'unit', 'description'};
    labels = {'DataType', 'Dim', 'Unit', 'Description'};
    values = cell(1, numel(fields));
    for i = 1:numel(fields)
        value = row.(fields{i});
        if i > 2 && isempty(value), continue; end
        if isempty(value), value = '<empty>'; end
        value = regexprep(value, '[\r\n]+', ' ');
        values{i} = sprintf('%s=%s', labels{i}, value);
    end
    description = strjoin(values(~cellfun(@isempty, values)), '; ');
end

function local_log(opts, format, varargin)
    message = sprintf(format, varargin{:});
    fprintf('%s', message);
    if isfield(opts, 'LogFcn') && ~isempty(opts.LogFcn)
        opts.LogFcn(strtrim(message));
    end
end
