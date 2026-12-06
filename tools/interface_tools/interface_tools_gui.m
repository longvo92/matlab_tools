function fig = interface_tools_gui(opts)
%INTERFACE_TOOLS_GUI Preview/sync interfaces and generate parameter M-files.
% Version: 2.3.0 (Interface tools bundle).
%
% AI agent usage:
%   Interactive tool for a human. Agents call the two backends headless with
%   the options the GUI uses (IncludeSharedSheets=false, preview first):
%     o = struct('Mode', 'preview', 'IncludeSharedSheets', false);
%     p = sync_bus_interfaces_from_excel(XLSX, SLDD, {'Sheet1'}, o);
%     rows = p.Selectable;  % then keep only the rows the user approved
%     o.Mode = 'apply'; o.SelectedChanges = p.Changes(rows, :);
%     o.ExpectedSnapshot = p.Snapshot;  % rejects edits made since preview
%     s = sync_bus_interfaces_from_excel(XLSX, SLDD, {'Sheet1'}, o);  % saves SLDD
%     generate_simulink_parameters(XLSX, fullfile(ROOT, 'architecture', 'Parameters.m'), 'all');
%   SLDD and the parameter file are SlddFile/ParametersFile from
%   interface_tools_config.json, resolved against the project ROOT (not pwd).
%   Apply writes the SLDD to disk and generation overwrites the M-file:
%   get the user's approval first.
%   Scripted GUI checks use ConfirmFcn and the html component's UserData
%   (Ready, Rows, Skipped, Revision, Log); see tests/testInterfaceTools.m.
%
%   interface_tools_gui
%   fig = interface_tools_gui(struct('ConfigFile', 'my_config.json'))
%
% Defaults are read from interface_tools_config.json beside this file.
% SourceXlsx is relative to the config folder; output paths are relative to
% ProjectRoot (or absolute). Empty ProjectRoot enables project discovery.
% Sheets affect SLDD only; parameter generation always processes ALL sheets.
% Preview lists every ADD/REMOVE/PROPERTY_DIFF as bus.element in a table.
% Tick individual element/property changes, then Apply selected. Preview is required.
% Referenced interfaces cannot be selected. Skipped Excel rows are listed with the reason.
% Ticks on unchanged rows return after the next Preview; Apply clears them.
% Reload rereads the workbook and keeps the sheet choice.
% Preview and Apply read only the selected Excel sheets and compare their buses.
% ADD requires the exact Status value Accept.
% REMOVE requires Status=remove in Excel; elements absent from Excel are kept.
%
% Apply asks for confirmation. opts.ConfirmFcn = @(message, title) true/false
% replaces the confirmation dialogs (automation/tests).
% Search and the action filter change only the view; hidden ticks are kept.
%
% The window is interface_tools_gui.html; MATLAB owns all state and checks every request.
% Requires MATLAB/Simulink R2024a+, that HTML file, and the two adjacent backend M-files.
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
    rememberedTicks = strings(0, 1);
    seenSheets = {};      % Survive a failed Reload, unlike view.Sheets.
    uncheckedSheets = {};
    revision = 0;
    sentLog = 0;
    busy = false;
    logLines = {'Ready. Choose an Excel workbook.'};
    logClock = tic;
    screen = get(groot, 'ScreenSize');
    windowSize = [min(1180, screen(3)-80), min(920, screen(4)-100)];

    page = fullfile(toolFolder, 'interface_tools_gui.html');
    if ~isfile(page)
        error('InterfaceTools:MissingPage', 'Interface page not found: %s', page);
    end
    view = struct('Source', '', 'Project', 'Automatic project discovery', ...
        'Parameters', config.ParametersFile, 'Sldd', config.SlddFile, 'SlddLevel', '', ...
        'Sheets', {{}}, 'SelectedSheets', {{}}, 'Unreadable', {{}}, ...
        'SheetCount', 'No workbook loaded', 'Detail', 'Run Preview, then tick changes to apply.', ...
        'Level', '', 'SourceError', '', 'Chosen', {{}}, 'CanPreview', false, 'CanGenerate', false, ...
        'Busy', false);

    fig = uifigure('Name', 'Interface Tools', 'Position', [40 40 windowSize], ...
        'Color', [0.94 0.94 0.97], 'CloseRequestFcn', @(~, ~) closeGui());
    layout = uigridlayout(fig, [1 1], 'Padding', [0 0 0 0]);
    html = uihtml(layout, 'Tag', 'InterfaceView', ...
        'HTMLEventReceivedFcn', @(~, event) handleEvent(event));
    html.HTMLSource = page;
    sendRows();
    pushState();
    if ~isempty(config.SourceXlsx)
        view.Source = config.SourceXlsx;
        loadExcel();
    end

    % ------------------------------------------------------------
    % Requests from the page (never trusted: names, types and rows are checked)
    % ------------------------------------------------------------
    function handleEvent(event)
        data = event.HTMLEventData;
        name = char(event.HTMLEventName);
        if strcmp(name, 'Ready')
            html.UserData.Ready = true;
            sendRows();
            pushState();
            sentLog = 0;
            sendEventToHTMLSource(html, 'LogReset', {});
            flushLog();
            return;
        end
        if busy, return; end
        switch name
            case 'Browse'
                browseExcel();
            case 'Load'
                if hasText(data, 'path')
                    view.Source = char(data.path);
                    loadExcel();
                end
            case 'Reload'
                loadExcel(true);
            case 'Sheet'
                if hasText(data, 'name') && isfield(data, 'value') && ...
                        islogical(data.value) && isscalar(data.value)
                    names = setdiff(view.SelectedSheets, {char(data.name)});
                    if data.value, names = [reshape(names, 1, []), {char(data.name)}]; end
                    selectSheets(names);
                end
            case 'Sheets'
                if isstruct(data) && isfield(data, 'names')
                    selectSheets(data.names);
                end
            case 'Preview'
                runTasks('preview');
            case 'Generate'
                runTasks('parameters');
            case 'Apply'
                if isCurrent(data), runTasks('sync', data); end
            case 'Tick'
                if isCurrent(data), tickRows(data); end
        end
    end

    function tf = hasText(data, field)
        tf = isstruct(data) && isscalar(data) && isfield(data, field) && ...
            (ischar(data.(field)) || isstring(data.(field)));
    end

    function tf = isCurrent(data)
        % Reject clicks made on rows of an older preview.
        tf = ~isempty(previewReport) && isstruct(data) && isscalar(data) && ...
            isfield(data, 'revision') && isequal(data.revision, revision);
    end

    function tickRows(data)
        if ~all(isfield(data, {'rows', 'value'})) || ~islogical(data.value) || ~isscalar(data.value)
            return;
        end
        rows = data.rows;
        if ~isnumeric(rows) || any(~ismember(rows(:), 1:numel(chosenRows))), return; end
        chosenRows(rows) = data.value & previewReport.Selectable(rows);
        pushState();
    end

    function selectSheets(names)
        if isempty(names), names = {}; end
        if ~iscellstr(names) && ~isstring(names) && ~ischar(names), return; end
        names = reshape(cellstr(names), 1, []);
        rememberTicks();
        view.SelectedSheets = reshape(view.Sheets(ismember(view.Sheets, names)), 1, []);
        uncheckedSheets = union(setdiff(uncheckedSheets, view.Sheets), setdiff(view.Sheets, view.SelectedSheets));
        updateSelectionCount();
        pushState();
    end

    % ------------------------------------------------------------
    % Select source XLSX / discover project
    % ------------------------------------------------------------
    function browseExcel()
        enableActions('off');
        restore = onCleanup(@() enableActions('on'));
        [filename, folder] = uigetfile( ...
            {'*.xlsx;*.xlsm', 'Excel workbooks (*.xlsx, *.xlsm)'}, ...
            'Select interface XLSX');
        if isequal(filename, 0), return; end
        if ~isvalid(fig), return; end
        clear restore;
        view.Source = fullfile(folder, filename);
        loadExcel();
    end

    function loadExcel(reload)
        if busy, return; end
        reload = nargin > 0 && reload;
        if reload
            rememberTicks();
        else
            rememberedTicks = strings(0, 1);
            seenSheets = {};
            uncheckedSheets = {};
        end
        enableActions('off');
        restoreButtons = onCleanup(@() enableActions('on'));
        source = strtrim(view.Source);
        view.SourceError = '';
        projectRoot = '';
        slddFile = '';
        parametersFile = '';
        knownSheets = strings(1, 0);
        unreadableSheets = strings(1, 0);
        view.Unreadable = {};
        view.Sheets = {};
        view.SelectedSheets = {};
        view.Project = 'Automatic project discovery';
        view.Sldd = config.SlddFile;
        view.SlddLevel = '';
        view.Parameters = config.ParametersFile;
        resetPreview();
        view.Detail = 'SLDD differences: run Preview to compare.';
        view.SheetCount = 'No sheets loaded';
        if isempty(source), return; end
        if ~isfile(source)
            failLoad('XLSX file does not exist: ' + string(source));
            return;
        end

        % Normalize relative XLSX paths before calling the backends.
        [resolved, info] = fileattrib(source);
        if resolved
            source = info.Name;
            view.Source = source;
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

            view.Project = projectRoot;
            if isempty(slddFile)
                view.Sldd = ['NOT FOUND: ' config.SlddFile];
                view.SlddLevel = 'error';
                appendLog('SLDD not found/ambiguous. Parameter generation is still available.');
            else
                view.Sldd = slddFile;
                if ~strcmpi(slddFile, local_resolvePath(config.SlddFile, projectRoot))
                    view.Sldd = ['AUTO-DETECTED: ' slddFile];
                    view.SlddLevel = 'warn';
                    appendLog('[WARNING] Configured SLDD not found; using the only SLDD in the project.');
                end
            end
            view.Parameters = parametersFile;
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
            view.Sheets = cellstr(knownSheets);
            view.SelectedSheets = view.Sheets(~ismember(view.Sheets, uncheckedSheets));
            updateSelectionCount();
            message = sprintf('Loaded %d interface sheet(s). Generate processes ALL sheets.', numel(knownSheets));
            added = setdiff(view.Sheets, seenSheets);
            if reload && ~isempty(seenSheets) && ~isempty(added)
                message = sprintf('%s New: %s.', message, strjoin(added, ', '));
            end
            seenSheets = union(seenSheets, view.Sheets);
            appendLog(message);
        catch ME
            failLoad('Error loading XLSX/project: ' + string(ME.message));
            uialert(fig, ME.message, 'Failed to load XLSX', 'Icon', 'error');
        end
    end

    function failLoad(message)
        view.SourceError = char(message);
        view.Level = 'error';
        appendLog(message);
    end

    function tf = isInterfaceSheet(cells)
        tf = false;
        for r = 1:size(cells, 1)
            headers = strings(1, size(cells, 2));
            for c = 1:size(cells, 2)
                v = cells{r, c};
                if ischar(v) || (isstring(v) && isscalar(v) && ~ismissing(v))
                    % Same normalization as normalizeHeader in the sync backend.
                    headers(c) = lower(regexprep(strtrim(string(v)), '[^a-zA-Z0-9]', ''));
                end
            end
            if any(headers == "bus") && any(headers == "element")
                tf = true;
                return;
            end
        end
    end

    function updateSelectionCount()
        view.SheetCount = sprintf('%d / %d model sheet(s) selected', ...
            numel(view.SelectedSheets), numel(knownSheets));
        view.Unreadable = cellstr(unreadableSheets);
        if ~isempty(unreadableSheets)
            view.SheetCount = sprintf('%s - %d unreadable sheet(s)', view.SheetCount, numel(unreadableSheets));
        end
        resetPreview();
        view.Detail = 'Run Preview to compare the selected sheets.';
        if ~isempty(rememberedTicks)
            view.Detail = sprintf('%s %d tick(s) will return if unchanged.', view.Detail, numel(rememberedTicks));
        end
    end

    % ------------------------------------------------------------
    % Run existing tools
    % ------------------------------------------------------------
    function runTasks(task, data)
        if busy, return; end
        enableActions('off');
        restoreButtons = onCleanup(@() enableActions('on'));
        source = strtrim(view.Source);
        doSync = ismember(task, {'preview', 'sync'});
        doParams = strcmp(task, 'parameters');
        doApply = strcmp(task, 'sync');
        selected = string(view.SelectedSheets);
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
            hidden = 0; % Reported by the page filter; used only in the question.
            if isfield(data, 'hidden') && isnumeric(data.hidden) && isscalar(data.hidden)
                hidden = data.hidden;
            end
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
        saved = false;
        appliedText = '';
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
                    saved = summary.Saved;
                    rememberedTicks = strings(0, 1);
                    chosenRows(:) = false; % Nothing left to remember after Apply.
                    appliedText = 'Nothing was saved. ';
                    if saved
                        appliedText = sprintf('Saved: %d added, %d removed, %d properties changed. ', ...
                            summary.Added, summary.Removed, summary.Updated);
                    end
                    appendLog(sprintf('Applied: ADD=%d REMOVE=%d UPDATE=%d SAVED=%d', ...
                        summary.Added, summary.Removed, summary.Updated, summary.Saved));
                end
                rememberTicks();
                resetPreview();
                view.Detail = 'Comparing Excel buses with SLDD ...';
                pushState();
                drawnow;
                previewReport = sync_bus_interfaces_from_excel(source, slddFile, requested, previewOptions);
                restoreTicks();
                sendRows();
                view.Detail = sprintf('%d to add, %d to remove, %d to change', ...
                    previewReport.ToAdd, previewReport.ToRemove, previewReport.MetadataMismatch);
                locked = sum(~previewReport.Selectable);
                if isempty(previewReport.Changes)
                    view.Detail = 'No differences to apply for the selected sheets.';
                elseif locked > 0
                    view.Detail = sprintf('%s - %d read-only (referenced SLDD)', view.Detail, locked);
                end
                skipped = height(previewReport.Skipped);
                if skipped > 0, view.Detail = sprintf('%s - %d not added (see Status)', view.Detail, skipped); end
                finished = sprintf('%s%d difference(s), %d can be applied.', appliedText, ...
                    height(previewReport.Changes), sum(previewReport.Selectable));
                if skipped > 0, finished = sprintf('%s %d not added.', finished, skipped); end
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
                    view.Level = 'warn';
                end
            end
            appendLog(finished);
        catch ME
            if ~isvalid(fig), return; end
            if doSync
                rememberTicks(); % Empty after a successful Apply.
                resetPreview();
                view.Detail = 'Run Preview again. See activity log.';
            end
            if saved
                % The SLDD is already on disk: only the table refresh failed.
                message = sprintf('%sThe table could not be refreshed: %s', appliedText, ME.message);
                appendLog(getReport(ME, 'extended', 'hyperlinks', 'off'));
                appendLog(message);
                view.Level = 'warn';
                uialert(fig, message, 'Saved, but refresh failed', 'Icon', 'warning');
                return;
            end
            appendLog(getReport(ME, 'extended', 'hyperlinks', 'off'));
            appendLog('ERROR: ' + string(ME.message));
            view.Level = 'error';
            fprintf(2, '\n%s\n', getReport(ME, 'extended', 'hyperlinks', 'off'));
            uialert(fig, ME.message, 'Tool failed', 'Icon', 'error');
        end
    end

    function enableActions(state)
        busy = strcmp(state, 'off');
        if ~isvalid(fig), return; end
        if busy, view.Level = ''; end
        view.Busy = busy;
        pushState();
        if busy, drawnow; end % Queued clicks must not start inside a cleanup.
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
        sendRows();
    end

    function tickKeys = changeKeys(report)
        % Value columns are included: a row that changed must be ticked again.
        tickKeys = strings(height(report.Changes), 1);
        for k = 1:height(report.Changes)
            tickKeys(k) = strjoin(string(table2cell(report.Changes(k, :))), char(31));
        end
    end

    function rememberTicks()
        % Without a preview, keep what an earlier one left behind.
        if ~isempty(previewReport)
            known = changeKeys(previewReport);
            rememberedTicks = known(chosenRows);
        end
    end

    function restoreTicks()
        chosenRows = false(height(previewReport.Changes), 1);
        if isempty(rememberedTicks), return; end
        chosenRows = ismember(changeKeys(previewReport), rememberedTicks) & previewReport.Selectable;
        appendLog(sprintf('Ticks kept: %d of %d. Changed or missing rows must be ticked again.', ...
            sum(chosenRows), numel(rememberedTicks)));
        rememberedTicks = strings(0, 1);
    end

    function sendRows()
        revision = revision + 1;
        rows = struct('Action', {}, 'Interface', {}, 'Property', {}, ...
            'SourceValue', {}, 'TargetValue', {}, 'Selectable', {}, 'Source', {});
        skipped = struct('Interface', {}, 'Reason', {}, 'Source', {});
        if ~isempty(previewReport)
            changes = previewReport.Changes;
            changes.Selectable = previewReport.Selectable;
            changes.Source = previewReport.Sources;
            rows = table2struct(changes);
            skipped = table2struct(previewReport.Skipped);
        end
        html.UserData.Rows = rows; % Readable mirror for tests.
        html.UserData.Skipped = skipped;
        html.UserData.Revision = revision;
        sendEventToHTMLSource(html, 'Rows', struct('Revision', revision, ...
            'Items', {num2cell(rows)}, 'Skipped', {num2cell(skipped)}));
    end

    function pushState()
        view.Chosen = num2cell(chosenRows);
        view.CanGenerate = ~isempty(parametersFile) && isempty(view.SourceError);
        view.CanPreview = view.CanGenerate && ~isempty(slddFile) && ~isempty(view.SelectedSheets);
        html.Data = view;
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
        if echo || toc(logClock) >= 0.1, flushLog(); end
        if echo, fprintf('[GUI] %s\n', message); end
    end

    function flushLog()
        if ~isvalid(fig), return; end
        html.UserData.Log = logLines; % Readable mirror for tests.
        fresh = logLines(sentLog+1:end);
        if ~isempty(fresh)
            sentLog = numel(logLines);
            sendEventToHTMLSource(html, 'Log', reshape(fresh, 1, []));
        end
        drawnow;
        logClock = tic;
    end

end

function message = local_applyMessage(changes, hidden, slddFile)
    removed = changes.Interface(strcmp(changes.Action, 'REMOVE'));
    lines = {sprintf('Save these changes to:\n%s\n', slddFile), ...
        sprintf('Add: %d   Remove: %d   Change: %d', sum(strcmp(changes.Action, 'ADD')), ...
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
