function fig = interface_tools_gui(opts)
%INTERFACE_TOOLS_GUI Preview/sync interfaces and generate parameter M-files.
% Version: 2.0.0 (Interface tools bundle).
%   interface_tools_gui
%   fig = interface_tools_gui(struct('ConfigFile', 'my_config.json'))
%
% Defaults are read from interface_tools_config.json beside this file.
% SourceXlsx is relative to the config folder; output paths are relative to
% ProjectRoot (or absolute). Empty ProjectRoot enables project discovery.
% Sheets affect SLDD only; parameter generation always processes ALL sheets.
% Preview lists every ADD/REMOVE/PROPERTY_DIFF as bus.element in a table.
% Tick individual element/property changes, then Apply selected. Preview is required.
% Referenced interfaces cannot be selected.
% Preview and Apply read only the selected Excel sheets and compare their buses.
% ADD requires the exact Status value Accept.
% REMOVE requires Status=remove in Excel; elements absent from Excel are kept.
%
% Apply asks for confirmation. opts.ConfirmFcn = @(message, title) true/false
% replaces the confirmation dialogs (automation/tests).
% Search and the action filter change only the view; hidden ticks are kept.
%
% Requires MATLAB/Simulink R2024a+ and the two adjacent backend M-files.
% SLDD operations read Data Interfaces directly from Architectural Data.
% No exporter or intermediate workbook is needed.
% Activity log streams backend progress and retains all session messages.
% New messages appear first. Disable Follow latest to pause the view.

    if nargin < 1, opts = struct(); end
    validateattributes(opts, {'struct'}, {'scalar'});
    toolFolder = fileparts(mfilename('fullpath'));
    configFile = fullfile(toolFolder, 'interface_tools_config.json');
    if isfield(opts, 'ConfigFile'), configFile = char(opts.ConfigFile); end
    confirmFcn = [];
    if isfield(opts, 'ConfirmFcn') && ~isempty(opts.ConfirmFcn)
        validateattributes(opts.ConfirmFcn, {'function_handle'}, {'scalar'});
        confirmFcn = opts.ConfirmFcn;
    end
    config = local_readConfig(configFile);
    addpath(toolFolder);

    projectRoot = '';
    slddFile = '';
    parametersFile = '';
    knownSheets = strings(1, 0);
    unreadableSheets = strings(1, 0);
    previewReport = [];
    chosenRows = false(0, 1);
    visibleRows = zeros(0, 1);
    busy = false;
    logLines = {'Ready. Choose an Excel workbook.'};
    logClock = tic;
    screen = get(groot, 'ScreenSize');
    windowSize = [min(1180, screen(3)-80), min(920, screen(4)-100)];

    fig = uifigure('Name', 'Interface Tools', ...
        'Position', [40 40 windowSize], 'Color', [0.97 0.98 0.99], ...
        'AutoResizeChildren', 'off', 'CloseRequestFcn', @(~, ~) closeGui());
    layout = uigridlayout(fig, [7 1], 'RowHeight', {28, 72, 320, 32, 32, 220, 180}, ...
        'Padding', [16 12 16 12], 'RowSpacing', 8, 'Scrollable', 'on');
    fig.SizeChangedFcn = @(~, ~) resizeLayout();
    uilabel(layout, 'Text', 'Interface Tools', 'FontSize', 20, 'FontWeight', 'bold');
    sourceGrid = uigridlayout(layout, [2 3], 'RowHeight', {30, 22}, ...
        'ColumnWidth', {90, '1x', 90}, 'Padding', [0 0 0 0]);
    uilabel(sourceGrid, 'Text', 'Source XLSX', 'FontWeight', 'bold');
    excelEdit = uieditfield(sourceGrid, 'text', 'Tag', 'SourceXlsx', ...
        'Placeholder', 'Select the Excel interface file...', ...
        'ValueChangedFcn', @(~, ~) loadExcel());
    browseButton = uibutton(sourceGrid, 'push', 'Text', 'Browse...', ...
        'ButtonPushedFcn', @(~, ~) browseExcel());
    uilabel(sourceGrid, 'Text', 'Project', 'FontWeight', 'bold');
    projectLabel = uilabel(sourceGrid, 'Text', 'Automatic project discovery', ...
        'Interpreter', 'none');
    projectLabel.Layout.Column = [2 3];

    sections = uigridlayout(layout, [1 2], 'ColumnWidth', {'1x', '2x'}, ...
        'Padding', [0 0 0 0], 'ColumnSpacing', 12);
    parameterPanel = uipanel(sections, 'Title', 'Parameter M-file', 'FontWeight', 'bold');
    pg = uigridlayout(parameterPanel, [5 1], ...
        'RowHeight', {20, 44, 24, 32, '1x'}, 'Padding', [12 10 12 10]);
    uilabel(pg, 'Text', 'Output file', 'FontWeight', 'bold');
    parametersLabel = uilabel(pg, 'Text', config.ParametersFile, ...
        'WordWrap', 'on', 'Interpreter', 'none');
    uilabel(pg, 'Text', 'Always processes ALL parameter sheets.');
    parameterButton = uibutton(pg, 'push', ...
        'Text', 'Generate Parameters', 'FontWeight', 'bold', 'Tag', 'GenerateParameters', ...
        'ButtonPushedFcn', @(~, ~) runTasks('parameters'));

    slddPanel = uipanel(sections, 'Title', 'SLDD interfaces', 'FontWeight', 'bold');
    sg = uigridlayout(slddPanel, [5 2], ...
        'RowHeight', {36, 22, '1x', 28, 32}, 'ColumnWidth', {'1x', '1x'}, ...
        'Padding', [12 8 12 8], 'RowSpacing', 4);
    slddLabel = uilabel(sg, 'Text', config.SlddFile, ...
        'WordWrap', 'on', 'Interpreter', 'none');
    slddLabel.Layout.Column = [1 2];
    sheetCountLabel = uilabel(sg, 'Text', 'Models / sheets: no workbook loaded');
    sheetCountLabel.Layout.Column = [1 2];
    sheetList = uilistbox(sg, 'Tag', 'SyncSheets', ...
        'Items', {}, 'Value', {}, 'Multiselect', 'on', ...
        'ValueChangedFcn', @(~, ~) updateSelectionCount(), ...
        'Tooltip', 'Use Ctrl or Shift to select multiple models.');
    sheetList.Layout.Column = [1 2];
    selectionGrid = uigridlayout(sg, [1 2], 'RowHeight', {28}, 'Padding', [0 0 0 0]);
    selectionGrid.Layout.Column = [1 2];
    selectButton = uibutton(selectionGrid, 'Text', 'Select all', ...
        'ButtonPushedFcn', @(~, ~) selectAllSheets());
    clearButton = uibutton(selectionGrid, 'Text', 'Clear selection', ...
        'ButtonPushedFcn', @(~, ~) clearSheets());
    previewButton = uibutton(sg, 'push', 'Text', '1. Preview differences', 'Tag', 'PreviewSldd', ...
        'FontWeight', 'bold', 'BackgroundColor', [0.10 0.37 0.67], 'FontColor', [1 1 1], ...
        'ButtonPushedFcn', @(~, ~) runTasks('preview'));
    syncButton = uibutton(sg, 'push', 'Text', '2. Apply selected (0)', 'Tag', 'SyncSldd', 'Enable', 'off', ...
        'FontWeight', 'bold', 'BackgroundColor', [0.12 0.48 0.25], 'FontColor', [1 1 1], ...
        'ButtonPushedFcn', @(~, ~) runTasks('sync'));
    actionButtons = [previewButton, syncButton, parameterButton];
    inputControls = [excelEdit, browseButton, sheetList, selectButton, clearButton];

    detailHeader = uigridlayout(layout, [1 3], ...
        'ColumnWidth', {145, 120, '1x'}, 'RowHeight', {32}, ...
        'Padding', [0 0 0 0], 'ColumnSpacing', 8);
    detailLabel = uilabel(detailHeader, 'Text', 'Run Preview, then tick changes to apply.', ...
        'FontWeight', 'bold');
    detailLabel.Layout.Row = 1;
    detailLabel.Layout.Column = 3;
    selectChangesButton = uibutton(detailHeader, 'Text', 'Select all shown', 'Tag', 'SelectChanges', ...
        'Tooltip', 'Tick every editable row that the filter shows.', ...
        'ButtonPushedFcn', @(~, ~) selectChanges(true));
    selectChangesButton.Layout.Row = 1;
    selectChangesButton.Layout.Column = 1;
    clearChangesButton = uibutton(detailHeader, 'Text', 'Clear all', 'Tag', 'ClearChanges', ...
        'Tooltip', 'Untick every row, including rows hidden by the filter.', ...
        'ButtonPushedFcn', @(~, ~) selectChanges(false));
    clearChangesButton.Layout.Row = 1;
    clearChangesButton.Layout.Column = 2;
    filterGrid = uigridlayout(layout, [1 3], 'ColumnWidth', {145, '1x', 190}, ...
        'RowHeight', {26}, 'Padding', [0 0 0 0], 'ColumnSpacing', 8);
    actionFilter = uidropdown(filterGrid, 'Tag', 'ActionFilter', ...
        'Items', {'All changes', 'ADD', 'REMOVE', 'PROPERTY_DIFF', 'Ticked', 'Read-only'}, ...
        'ValueChangedFcn', @(~, ~) refreshTable());
    searchEdit = uieditfield(filterGrid, 'text', 'Tag', 'SearchChanges', ...
        'Placeholder', 'Search bus, element, property or value...', ...
        'ValueChangingFcn', @(~, event) refreshTable(event.Value), ...
        'ValueChangedFcn', @(~, ~) refreshTable());
    shownLabel = uilabel(filterGrid, 'Text', '', 'Tag', 'ShownCount', ...
        'HorizontalAlignment', 'right');
    detailTable = uitable(layout, 'Tag', 'InterfaceDifferences', ...
        'Data', cell(0, 6), 'ColumnName', {'Apply', 'Action', 'Bus.Element', 'Property', 'XLSX', 'SLDD'}, ...
        'ColumnFormat', {'logical', 'char', 'char', 'char', 'char', 'char'}, ...
        'ColumnWidth', {50, 120, 210, 95, '1x', '1x'}, 'RowName', {}, ...
        'ColumnEditable', [true false false false false false], ...
        'CellEditCallback', @(~, event) editChange(event));
    inputControls = [inputControls, selectChangesButton, clearChangesButton, detailTable, actionFilter, searchEdit];
    logPanel = uipanel(layout, 'Title', 'Activity log', 'FontWeight', 'bold');
    logGrid = uigridlayout(logPanel, [2 1], 'RowHeight', {22, '1x'}, ...
        'Padding', [8 6 8 6], 'RowSpacing', 4);
    logHeader = uigridlayout(logGrid, [1 2], 'ColumnWidth', {'1x', 190}, 'Padding', [0 0 0 0]);
    logState = uilabel(logHeader, 'Text', 'Ready', 'Tag', 'ActivityStatus');
    followLog = uicheckbox(logHeader, 'Text', 'Follow latest (newest first)', 'Value', true, 'Tag', 'FollowLog', ...
        'ValueChangedFcn', @(~, ~) flushLog());
    logArea = uitextarea(logGrid, 'Editable', 'off', 'Value', logLines, ...
        'Tag', 'ActivityLog', 'FontName', 'Consolas', 'WordWrap', 'on');
    resizeLayout();
    if ~isempty(config.SourceXlsx)
        excelEdit.Value = config.SourceXlsx;
        loadExcel();
    end

    % ------------------------------------------------------------
    % Select source XLSX / discover project
    % ------------------------------------------------------------
    function resizeLayout()
        % Keep the table usable on short displays; overflow scrolls as a whole.
        fixedHeight = 28 + 72 + 320 + 32 + 32 + 180 + 24 + 6*8;
        layout.RowHeight{6} = max(220, fig.Position(4) - fixedHeight);
        valueWidth = {'1x', '1x'};
        if fig.Position(3) < 1000, valueWidth = {330, 330}; end % Scroll, do not clip.
        detailTable.ColumnWidth(5:6) = valueWidth;
    end

    function browseExcel()
        [filename, folder] = uigetfile( ...
            {'*.xlsx;*.xlsm', 'Excel workbooks (*.xlsx, *.xlsm)'}, ...
            'Select interface XLSX');
        if isequal(filename, 0), return; end
        if ~isvalid(fig), return; end
        excelEdit.Value = fullfile(folder, filename);
        loadExcel();
    end

    function loadExcel()
        if busy, return; end
        enableActions('off');
        restoreButtons = onCleanup(@() enableActions('on'));
        source = strtrim(excelEdit.Value);
        projectRoot = '';
        slddFile = '';
        parametersFile = '';
        knownSheets = strings(1, 0);
        unreadableSheets = strings(1, 0);
        sheetList.Items = {};
        sheetList.Value = {};
        projectLabel.Text = 'Automatic project discovery';
        slddLabel.Text = config.SlddFile;
        slddLabel.FontColor = [0.37 0.40 0.45];
        parametersLabel.Text = config.ParametersFile;
        resetPreview();
        detailLabel.Text = 'SLDD differences: run Preview to compare.';
        sheetCountLabel.Text = 'No sheets loaded';
        if isempty(source), return; end
        if ~isfile(source)
            appendLog('XLSX file does not exist: ' + string(source));
            return;
        end

        % Normalize relative XLSX paths before calling the backends.
        [resolved, info] = fileattrib(source);
        if resolved
            source = info.Name;
            excelEdit.Value = source;
        end

        try
            if isempty(config.ProjectRoot)
                projectRoot = findProjectRoot(source, toolFolder, config);
            else
                projectRoot = config.ProjectRoot;
                if ~isfolder(projectRoot)
                    error('Configured ProjectRoot does not exist: %s', projectRoot);
                end
            end
            parametersFile = local_resolvePath(config.ParametersFile, projectRoot);
            slddFile = findProjectSldd(projectRoot, config.SlddFile);

            projectLabel.Text = projectRoot;
            if isempty(slddFile)
                slddLabel.Text = ['NOT FOUND: ' config.SlddFile];
                slddLabel.FontColor = [0.75 0.20 0.18];
                appendLog('SLDD not found/ambiguous. Parameter generation is still available.');
            else
                slddLabel.Text = slddFile;
                if ~strcmpi(slddFile, local_resolvePath(config.SlddFile, projectRoot))
                    slddLabel.Text = ['AUTO-DETECTED: ' slddFile];
                    slddLabel.FontColor = [0.70 0.40 0];
                    appendLog('[WARNING] Configured SLDD not found; using the only SLDD in the project.');
                end
            end
            projectLabel.Tooltip = projectRoot;
            slddLabel.Tooltip = slddLabel.Text;
            parametersLabel.Text = parametersFile;
            parametersLabel.Tooltip = parametersFile;
            appendLog('Source XLSX: ' + string(source));
            appendLog('SLDD: ' + string(slddFile));
            appendLog('Project: ' + string(projectRoot));

            sheets = string(sheetnames(source));
            for k = 1:numel(sheets)
                try
                    header = readcell(source, 'Sheet', char(sheets(k)), ...
                        'Range', '1:40');
                    if isInterfaceSheet(header)
                        knownSheets(end+1) = sheets(k); %#ok<AGROW>
                    end
                catch ME
                    unreadableSheets(end+1) = sheets(k); %#ok<AGROW>
                    appendLog(sprintf('[WARNING] Cannot read sheet %s: %s', sheets(k), ME.message));
                end
            end
            sheetList.Items = cellstr(knownSheets);
            sheetList.Value = sheetList.Items;
            updateSelectionCount();
            appendLog(sprintf('Loaded %d interface sheet(s). Generate processes ALL sheets.', ...
                numel(knownSheets)));
        catch ME
            appendLog('Error loading XLSX/project: ' + string(ME.message));
            uialert(fig, ME.message, 'Failed to load XLSX', 'Icon', 'error');
        end
    end

    function tf = isInterfaceSheet(cells)
        tf = false;
        for r = 1:size(cells, 1)
            headers = strings(1, size(cells, 2));
            for c = 1:size(cells, 2)
                v = cells{r, c};
                if ischar(v) || (isstring(v) && isscalar(v) && ~ismissing(v))
                    % Same normalization as the sync backend.
                    headers(c) = lower(regexprep(string(v), '[\s_\-]+', ''));
                end
            end
            if any(headers == "bus") && any(headers == "element")
                tf = true;
                return;
            end
        end
    end

    function selectAllSheets()
        sheetList.Value = sheetList.Items;
        updateSelectionCount();
    end

    function clearSheets()
        sheetList.Value = {};
        updateSelectionCount();
    end

    function updateSelectionCount()
        sheetCountLabel.Text = sprintf('%d / %d model(s) selected for SLDD sync', ...
            numel(sheetList.Value), numel(knownSheets));
        sheetCountLabel.Tooltip = '';
        if ~isempty(unreadableSheets)
            sheetCountLabel.Text = sprintf('%s - %d unreadable sheet(s)', ...
                sheetCountLabel.Text, numel(unreadableSheets));
            sheetCountLabel.Tooltip = strjoin(unreadableSheets, ', ');
        end
        resetPreview();
        detailLabel.Text = 'SLDD differences: selection changed. Run Preview to compare.';
    end

    % ------------------------------------------------------------
    % Run existing tools
    % ------------------------------------------------------------
    function runTasks(task)
        if busy, return; end
        enableActions('off');
        restoreButtons = onCleanup(@() enableActions('on'));
        source = strtrim(excelEdit.Value);
        doSync = ismember(task, {'preview', 'sync'});
        doParams = strcmp(task, 'parameters');
        doApply = strcmp(task, 'sync');
        selected = string(sheetList.Value);
        selected = selected(:).';

        if ~isfile(source)
            uialert(fig, 'Select a valid XLSX first.', 'Missing XLSX');
            return;
        end
        if isempty(projectRoot) || isempty(parametersFile)
            uialert(fig, 'Project root is unresolved. Check ProjectRoot in the config.', ...
                'Project not found');
            return;
        end
        if doSync
            if isempty(selected)
                uialert(fig, 'Select at least one model/sheet to sync.', 'No model');
                return;
            end
            if isempty(slddFile) || ~isfile(slddFile)
                uialert(fig, 'Cannot find exactly one SLDD in the project.', ...
                    'SLDD not found');
                return;
            end
        end
        if doParams && ~isfolder(fileparts(parametersFile))
            uialert(fig, sprintf('Parameter output folder does not exist:\n%s', fileparts(parametersFile)), ...
                'Missing target folder');
            return;
        end
        if doApply
            if isempty(previewReport)
                appendLog('Run Preview and tick element/property changes before applying.');
                return;
            end
            chosen = chosenRows & previewReport.Selectable;
            if ~any(chosen)
                appendLog('No editable changes selected.');
                return;
            end
            hidden = sum(chosen) - sum(chosen(visibleRows));
            message = local_applyMessage(previewReport.Changes(chosen, :), hidden, slddFile);
            if ~confirmAction(message, 'Confirm SLDD changes', 'Apply')
                appendLog('Apply cancelled. SLDD was not changed.');
                return;
            end
        end
        if doParams && isfile(parametersFile)
            message = sprintf('Parameter file already exists and will be overwritten:\n%s', parametersFile);
            if ~confirmAction(message, 'Confirm overwrite', 'Overwrite'), return; end
        end

        finished = 'Finished successfully.';
        try
            local_requireOwnBackends(toolFolder);
            if doSync
                appendLog(sprintf('%s: %d model(s): %s', upper(task), numel(selected), strjoin(selected, ', ')));
                requested = cellstr(selected);
                previewOptions = struct('Mode', 'preview', 'IncludeSharedSheets', false, ...
                    'LogFcn', @(message) appendLog(message, false));
                if doApply
                    applyOptions = previewOptions;
                    applyOptions.Mode = 'apply';
                    applyOptions.SelectedChanges = previewReport.Changes(chosen, :);
                    applyOptions.ExpectedSnapshot = previewReport.Snapshot;
                    appendLog(sprintf('Applying %d selected changes ...', sum(chosen)));
                    summary = sync_bus_interfaces_from_excel(source, slddFile, requested, applyOptions);
                    appendLog(sprintf('Applied: ADD=%d REMOVE=%d UPDATE=%d SAVED=%d', ...
                        summary.Added, summary.Removed, summary.Updated, summary.Saved));
                end
                resetPreview();
                detailLabel.Text = 'Comparing Excel buses with SLDD ...';
                drawnow;
                previewReport = sync_bus_interfaces_from_excel(source, slddFile, requested, previewOptions);
                chosenRows = false(height(previewReport.Changes), 1);
                refreshTable();
                detailLabel.Text = sprintf('%d ADD, %d REMOVE, %d PROPERTY_DIFF', ...
                    previewReport.ToAdd, previewReport.ToRemove, previewReport.MetadataMismatch);
                locked = sum(~previewReport.Selectable);
                if isempty(previewReport.Changes)
                    detailLabel.Text = 'No differences to apply for the selected sheets.';
                elseif locked > 0
                    detailLabel.Text = sprintf('%s - %d read-only (referenced SLDD)', detailLabel.Text, locked);
                end
                updateApplyState();
                appendLog(sprintf('Preview: %d ADD, %d REMOVE, %d PROPERTY_DIFF; %d editable changes.', ...
                    previewReport.ToAdd, previewReport.ToRemove, previewReport.MetadataMismatch, ...
                    sum(previewReport.Selectable)));
                appendLog('ADD requires exact Status=Accept. REMOVE requires Status=remove in Excel.');
                appendLog(sprintf('%d matching Data Interfaces; tick local element/property changes to apply.', ...
                    height(previewReport.Interfaces)));
            end
            if doParams
                appendLog('Generating ALL parameter sheets ...');
                drawnow;
                parameterOptions = struct('LogFcn', @(message) appendLog(message, false));
                result = generate_simulink_parameters(source, parametersFile, 'all', parameterOptions);
                appendLog('Generated: ' + string(parametersFile));
                if result.Warnings > 0
                    finished = sprintf('Finished with %d warning(s). Check the log for skipped rows.', ...
                        result.Warnings);
                    logState.FontColor = [0.70 0.40 0];
                end
            end
            appendLog(finished);
        catch ME
            if ~isvalid(fig), return; end
            if doSync
                resetPreview();
                detailLabel.Text = 'Run Preview again. See activity log.';
            end
            appendLog(getReport(ME, 'extended', 'hyperlinks', 'off'));
            appendLog('ERROR: ' + string(ME.message));
            logState.FontColor = [0.75 0.20 0.18];
            fprintf(2, '\n%s\n', getReport(ME, 'extended', 'hyperlinks', 'off'));
            uialert(fig, ME.message, 'Tool failed', 'Icon', 'error');
        end
    end

    function enableActions(state)
        busy = strcmp(state, 'off');
        if ~isvalid(fig), return; end
        fig.Pointer = 'arrow';
        if busy
            fig.Pointer = 'watch';
            logState.FontColor = [0 0 0];
        end
        controls = [actionButtons, inputControls];
        for k = 1:numel(controls)
            controls(k).Enable = state;
        end
        if strcmp(state, 'on'), updateApplyState(); end
    end

    function closeGui()
        % Keep controls alive until the current operation and cleanup finish.
        if busy
            appendLog('Still working. Close the window when the operation finishes.');
        else
            delete(fig);
        end
    end

    function resetPreview()
        previewReport = [];
        chosenRows = false(0, 1);
        actionFilter.Value = 'All changes';
        searchEdit.Value = '';
        refreshTable();
        syncButton.Enable = 'off';
        syncButton.Text = '2. Apply selected (0)';
    end

    function editChange(event)
        if isempty(previewReport), return; end
        row = event.Indices(1);
        if event.Indices(2) ~= 1, return; end
        if row > numel(visibleRows), return; end
        source = visibleRows(row);
        chosenRows(source) = logical(event.NewData) && previewReport.Selectable(source);
        detailTable.Data{row, 1} = chosenRows(source);
        updateApplyState();
    end

    function selectChanges(selected)
        if isempty(previewReport), return; end
        if selected
            chosenRows(visibleRows) = previewReport.Selectable(visibleRows);
        else
            chosenRows(:) = false;
        end
        refreshTable();
        updateApplyState();
    end

    function updateApplyState()
        count = 0;
        if ~isempty(previewReport)
            count = sum(chosenRows & previewReport.Selectable);
        end
        syncButton.Text = sprintf('2. Apply selected (%d)', count);
        syncButton.Enable = 'off';
        if count > 0, syncButton.Enable = 'on'; end
    end

    function refreshTable(query)
        % Refresh while typing, so a click never reaches rows of an older search.
        % Filtering changes only the view; ticks stay in chosenRows.
        removeStyle(detailTable);
        if isempty(previewReport)
            visibleRows = zeros(0, 1);
            detailTable.Data = cell(0, 6);
            shownLabel.Text = '';
            return;
        end
        changes = previewReport.Changes;
        keep = true(height(changes), 1);
        switch actionFilter.Value
            case {'ADD', 'REMOVE', 'PROPERTY_DIFF'}
                keep = strcmp(changes.Action, actionFilter.Value);
            case 'Ticked'
                keep = chosenRows;
            case 'Read-only'
                keep = ~previewReport.Selectable;
        end
        if nargin < 1, query = searchEdit.Value; end
        query = strtrim(query);
        if ~isempty(query)
            found = contains(string(table2cell(changes)), query, 'IgnoreCase', true);
            keep = keep & any(reshape(found, height(changes), width(changes)), 2);
        end
        visibleRows = find(keep);
        detailTable.Data = [num2cell(chosenRows(visibleRows)), table2cell(changes(visibleRows, :))];
        shownLabel.Text = sprintf('%d of %d shown', numel(visibleRows), height(changes));
        colors = {'ADD', [0.88 0.96 0.89]; 'REMOVE', [0.99 0.89 0.88]; 'PROPERTY_DIFF', [1.00 0.96 0.83]};
        for k = 1:size(colors, 1)
            rows = find(strcmp(changes.Action(visibleRows), colors{k, 1}));
            if ~isempty(rows)
                addStyle(detailTable, uistyle('BackgroundColor', colors{k, 2}), ...
                    'cell', [rows, repmat(2, numel(rows), 1)]);
            end
        end
        rows = find(~previewReport.Selectable(visibleRows));
        if ~isempty(rows)
            addStyle(detailTable, uistyle('FontColor', [0.45 0.45 0.45], 'FontAngle', 'italic'), 'row', rows);
        end
    end

    function accepted = confirmAction(message, titleText, actionText)
        if ~isempty(confirmFcn)
            accepted = isequal(confirmFcn(message, titleText), true);
            return;
        end
        choice = uiconfirm(fig, message, titleText, 'Icon', 'warning', ...
            'Options', {actionText, 'Cancel'}, 'DefaultOption', 2, 'CancelOption', 2);
        accepted = strcmp(choice, actionText);
    end

    function appendLog(message, echo)
        if ~isvalid(fig), return; end
        if nargin < 2, echo = true; end
        message = char(string(message));
        lines = regexp(strtrim(message), '\r\n|\n|\r', 'split');
        stamp = char(datetime('now', 'Format', 'HH:mm:ss'));
        entries = cell(numel(lines), 1);
        for k = 1:numel(lines)
            entries{k} = sprintf('[%s] %s', stamp, lines{k});
        end
        logLines{end+1, 1} = strjoin(entries, newline);
        logState.Text = lines{end};
        logState.Tooltip = message;
        if echo || toc(logClock) >= 0.1, flushLog(); end
        if echo, fprintf('[GUI] %s\n', message); end
    end

    function flushLog()
        if ~isvalid(fig) || ~followLog.Value, return; end
        logArea.Value = flipud(logLines);
        drawnow;
        if ~isvalid(fig), return; end
        scroll(logArea, 'top');
        logClock = tic;
    end

end

function message = local_applyMessage(changes, hidden, slddFile)
    removed = changes.Interface(strcmp(changes.Action, 'REMOVE'));
    lines = {sprintf('Save these changes to:\n%s\n', slddFile), ...
        sprintf('ADD: %d   REMOVE: %d   PROPERTY_DIFF: %d', sum(strcmp(changes.Action, 'ADD')), ...
        numel(removed), sum(strcmp(changes.Action, 'PROPERTY_DIFF')))};
    if hidden > 0
        lines{end+1} = sprintf('%d selected change(s) are hidden by the current filter.', hidden);
    end
    if ~isempty(removed)
        shown = min(5, numel(removed));
        lines{end+1} = ['To be removed: ' strjoin(reshape(removed(1:shown), 1, []), ', ')];
        if numel(removed) > shown
            lines{end} = sprintf('%s and %d more', lines{end}, numel(removed) - shown);
        end
    end
    message = strjoin(lines, newline);
end

function local_requireOwnBackends(toolFolder)
% A same-named file in the current folder would run instead of the bundled one.
    names = {'sync_bus_interfaces_from_excel', 'generate_simulink_parameters'};
    for k = 1:numel(names)
        found = which(names{k});
        if isempty(found)
            error('InterfaceTools:MissingBackend', 'Backend not found: %s.m in %s.', names{k}, toolFolder);
        elseif ~strcmpi(fileparts(found), toolFolder)
            error('InterfaceTools:ShadowedBackend', ...
                'Another copy of %s would run: %s. Change folder or remove that copy.', names{k}, found);
        end
    end
end

function projectRoot = findProjectRoot(xlsxFile, guiFolder, config)
% Search parent folders from XLSX first, then GUI script, then MATLAB pwd.
% Also supports MATLAB started immediately above the configured project folder.
    seeds = {fileparts(char(xlsxFile)), guiFolder, pwd};
    for i = 1:numel(seeds)
        folder = seeds{i};
        while ~isempty(folder)
            [~, name] = fileparts(folder);
            candidates = {};
            if strcmpi(name, config.ProjectFolderName)
                candidates{end+1} = folder; %#ok<AGROW>
            end
            if isfolder(fullfile(folder, config.ArchitectureFolder))
                candidates{end+1} = folder; %#ok<AGROW>
            end
            candidates{end+1} = fullfile(folder, config.ProjectFolderName); %#ok<AGROW>
            for k = 1:numel(candidates)
                p = candidates{k};
                if isfolder(fullfile(p, config.ArchitectureFolder))
                    projectRoot = p;
                    return;
                end
            end
            parent = fileparts(folder);
            if strcmp(parent, folder), break; end
            folder = parent;
        end
    end
    error('Could not locate project root. Set ProjectRoot in the config or place XLSX inside the project.');
end

function slddFile = findProjectSldd(projectRoot, configuredFile)
% Prefer fixed default; otherwise accept ONLY one project-local SLDD.
    defaultFile = local_resolvePath(configuredFile, projectRoot);
    if isfile(defaultFile)
        slddFile = defaultFile;
        return;
    end

    matches = dir(fullfile(projectRoot, '**', '*.sldd'));
    matches = matches(~[matches.isdir]);
    if isscalar(matches)
        slddFile = fullfile(matches(1).folder, matches(1).name);
    else
        slddFile = '';
    end
end

function config = local_readConfig(configFile)
    if ~isfile(configFile)
        error('InterfaceTools:Config', 'Config file not found: %s', configFile);
    end
    [~, info] = fileattrib(configFile);
    configFolder = fileparts(info.Name);
    config = jsondecode(fileread(configFile));
    names = {'SourceXlsx', 'ProjectRoot', 'ProjectFolderName', 'ArchitectureFolder', ...
        'SlddFile', 'ParametersFile'};
    allowed = [names, {'ExportXlsx'}]; % Accept legacy configs; export path is unused.
    if ~isstruct(config) || ~isscalar(config) || ...
            ~all(isfield(config, names)) || ~all(ismember(fieldnames(config), allowed))
        error('InterfaceTools:Config', 'Config must contain exactly: %s.', strjoin(names, ', '));
    end
    for k = 1:numel(names)
        name = names{k};
        value = config.(name);
        if ~(ischar(value) && (isrow(value) || isempty(value)))
            error('InterfaceTools:Config', 'Config %s must be a text value.', name);
        end
        config.(name) = strtrim(value);
        if k > 2 && isempty(config.(name))
            error('InterfaceTools:Config', 'Config %s must not be empty.', name);
        end
    end
    if ~isempty(config.ProjectRoot)
        config.ProjectRoot = local_resolvePath(config.ProjectRoot, configFolder);
    end
    if ~isempty(config.SourceXlsx)
        config.SourceXlsx = local_resolvePath(config.SourceXlsx, configFolder);
    end
end

function path = local_resolvePath(path, root)
% Resolve relative paths without requiring the output file to exist.
    if ispc
        absolute = ~isempty(regexp(path, '^([A-Za-z]:[\\/]|\\\\)', 'once'));
    else
        absolute = startsWith(path, '/');
    end
    if ~absolute, path = fullfile(root, path); end
end
