function testInterfaceTools(scope)
%TESTINTERFACETOOLS Exercise interface tools using temporary synthetic data.
% Requires live MATLAB/Simulink R2024a+. No production files are read or edited.
% testInterfaceTools('review') runs only the review regression cases.
    if nargin < 1, scope = 'all'; end
    scope = validatestring(scope, {'all', 'review'});
    repo = fileparts(fileparts(mfilename('fullpath')));
    toolFolder = fullfile(repo, 'tools', 'interface_tools');
    previousPath = path;
    previousFolder = pwd;
    sandbox = tempname;
    mkdir(sandbox);
    restore = onCleanup(@() local_restore(previousPath, previousFolder, sandbox));
    addpath(toolFolder);
    addpath(sandbox, '-begin');
    cd(sandbox);
    mkdir('arch');
    if strcmp(scope, 'review')
        local_testReviewedRegressions(sandbox);
        local_testSafetyRegressions(sandbox);
        local_testUsability(sandbox);
        local_testHeaderParity(sandbox, toolFolder);
        return;
    end
    dictionary = fullfile(sandbox, 'arch', 'test.sldd');
    dd = Simulink.dictionary.archdata.create(dictionary);
    dictCleanup = onCleanup(@() local_close(dd));
    bus = addDataInterface(dd, 'BusA');
    source = {'Bus', 'Element', 'DataType', 'Dim', 'Status', 'Parameter', 'Value'};
    for k = 1:25
        name = sprintf('Keep%02d', k);
        elem = addElement(bus, name);
        elem.Type.DataType = 'uint8';
        elem.Dimensions = '1';
        source(end+1, :) = {'BusA', name, 'double', '1', 'Accept', sprintf('pA%02d', k), k}; %#ok<AGROW>
    end
    for k = 1:35
        source(end+1, :) = {'BusA', sprintf('New%02d', k), 'double', '1', 'Accept', '', ''}; %#ok<AGROW>
    end
    source(end+1, :) = {'BusA', 'Old', '', '', 'remove', '', ''};
    addElement(bus, 'Old');
    addElement(bus, 'Shared');
    other = addDataInterface(dd, 'BusB');
    addElement(other, 'Safe');
    save(dd);
    close(dd);
    writecell(source, 'source.xlsx', 'Sheet', 'ModelA');
    sourceB = [source(1, :); {'BusA', 'Shared', 'double', '1', 'Accept', 'pShared', 9}; ...
        {'BusB', 'Safe', 'double', '1', 'Accept', 'pSafe', 10}];
    writecell(sourceB, 'source.xlsx', 'Sheet', 'ModelB');
    local_write('sldd2excel_main.m', ...
        'error(''Exporter must never be called.'');');
    config = jsondecode(fileread(fullfile(toolFolder, 'interface_tools_config.json')));
    config.SourceXlsx = 'source.xlsx';
    config.ProjectRoot = ''; % Discover via the custom architecture marker.
    config.ArchitectureFolder = 'arch';
    config.SlddFile = 'arch/test.sldd';
    config.ParametersFile = 'arch/parameters.m';
    % Legacy config/path remains accepted but must never be touched.
    config.ExportXlsx = 'missing/export.xlsx';
    local_write('export.xlsx', 'legacy export sentinel');
    legacyExport = local_bytes('export.xlsx');
    configFile = fullfile(sandbox, 'config.json');
    local_write(configFile, jsonencode(config));
    before = local_bytes(dictionary);
    [console, summary] = evalc('sync_bus_interfaces_from_excel(''source.xlsx'', dictionary, ''ModelA'', ''export.xlsx'', ''preview'')');
    assert(summary.ToAdd == 35 && summary.ToRemove == 1 && summary.MetadataMismatch == 25);
    assert(height(summary.Changes) == 61 && ~summary.Saved);
    assert(all(ismember(summary.Changes.Action, {'ADD', 'REMOVE', 'PROPERTY_DIFF'})), ...
        'Interface previews must contain differences only.');
    add = summary.Changes(strcmp(summary.Changes.Interface, 'BusA.New01'), :);
    removed = summary.Changes(strcmp(summary.Changes.Interface, 'BusA.Old'), :);
    assert(strcmp(add.Property{1}, 'element') && contains(add.SourceValue{1}, 'DataType=double'));
    assert(contains(add.SourceValue{1}, 'Dim=1') && strcmp(add.TargetValue{1}, '<missing>'));
    assert(strcmp(removed.SourceValue{1}, 'Status=remove'));
    assert(contains(removed.TargetValue{1}, 'DataType=double') && contains(removed.TargetValue{1}, 'Dim=1'));
    assert(contains(console, 'BusA.New35') && contains(console, 'BusA.Keep25'));
    assert(isequal(before, local_bytes(dictionary)), 'Preview changed the dictionary.');
    assert(isequal(legacyExport, local_bytes('export.xlsx')));
    assert(~any(strcmp(summary.Changes.Interface, 'BusA.Shared')));
    assert(~any(startsWith(summary.Changes.Interface, 'BusB.')));

    fig = interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(varargin) true));
    figCleanup = onCleanup(@() delete(fig));
    assert(numel(findall(fig, 'Tag', 'InterfaceView').Data.Sheets) == 2);
    local_send(fig, 'Sheets', struct('names', {{'ModelA'}}));
    local_send(fig, 'Preview', '');
    assert(size(local_rows(fig), 1) == 61);
    shown = local_rows(fig);
    assert(isequal(shown(:, 2:end), table2cell(summary.Changes)));
    drawnow;
    html = findall(fig, 'Tag', 'InterfaceView');
    assert(isscalar(html) && isfile(html.HTMLSource));
    waited = tic;
    while ~isfield(html.UserData, 'Ready') && toc(waited) < 30
        pause(0.2);
    end
    assert(isfield(html.UserData, 'Ready'), 'The real page did not start.');
    originalPosition = fig.Position;
    fig.Position = [40 40 720 668];
    drawnow;
    pause(1);
    exportapp(fig, fullfile(sandbox, 'gui-narrow.png'));
    fig.Position = originalPosition;
    drawnow;
    assert(numel(html.UserData.Log) > 60);
    logText = local_log(fig);
    assert(contains(logText, '[READ XLSX]') && contains(logText, '[READ SLDD]'));
    assert(contains(logText, '[COMPARE]') && contains(logText, '[ADD] BusA.New35'));
    assert(contains(logText, '[REMOVE] BusA.Old') && contains(logText, '[PROPERTY_DIFF]'));
    shown = local_rows(fig);
    assert(any(strcmp(shown(:, 3), 'BusA.New35')));
    assert(isequal(before, local_bytes(dictionary)));
    shown = local_rows(fig);
    assert(local_ticked(fig) == 0 && ~any(cell2mat(shown(:, 1))));
    local_tick(fig, 1:size(local_rows(fig), 1), true);
    shown = local_rows(fig);
    assert(sum(cell2mat(shown(:, 1))) == 61);
    local_tick(fig, 1:size(local_rows(fig), 1), false);
    assert(local_ticked(fig) == 0);
    shown = local_rows(fig);
    propertyRow = find(strcmp(shown(:, 2), 'PROPERTY_DIFF'), 1);
    local_tick(fig, propertyRow, true);
    shown = local_rows(fig);
    assert(shown{propertyRow, 1});
    shown = local_rows(fig);
    addRow = find(strcmp(shown(:, 3), 'BusA.New01'), 1);
    shown = local_rows(fig);
    removeRow = find(strcmp(shown(:, 3), 'BusA.Old'), 1);
    shown = local_rows(fig);
    assert(strcmp(shown{addRow, 4}, 'element') && contains(shown{addRow, 5}, 'DataType=double'));
    shown = local_rows(fig);
    assert(strcmp(shown{addRow, 6}, '<missing>'));
    shown = local_rows(fig);
    assert(strcmp(shown{removeRow, 5}, 'Status=remove') && contains(shown{removeRow, 6}, 'Dim=1'));
    local_tick(fig, addRow, true);
    local_tick(fig, removeRow, true);
    assert(local_ticked(fig) == 3);
    drawnow; pause(1); % Let the web UI paint before capturing the controls.
    exportapp(fig, fullfile(sandbox, 'gui-selected.png'));
    local_apply(fig);
    assert(size(local_rows(fig), 1) == 58 && local_ticked(fig) == 0);
    logText = local_log(fig);
    assert(contains(logText, '[+] BusA.New01') && contains(logText, '[-] BusA.Old'));
    assert(contains(logText, '[SAVED]') && contains(logText, 'Applied: ADD=1 REMOVE=1 UPDATE=1 SAVED=1'));
    assert(contains(logText, '[~] BusA.Keep01 [dataType]'));
    dd = Simulink.dictionary.archdata.open(dictionary);
    bus = getInterface(dd, 'BusA');
    assert(any(strcmp({bus.Elements.Name}, 'New01')) && ~any(strcmp({bus.Elements.Name}, 'New02')));
    assert(~any(strcmp({bus.Elements.Name}, 'Old')));
    assert(strcmp(getElement(bus, 'Keep01').Type.DataType, 'double'));
    assert(strcmp(getElement(bus, 'Keep02').Type.DataType, 'uint8'));
    close(dd);
    local_send(fig, 'Sheets', struct('names', {{'ModelB'}}));
    assert(isempty(local_rows(fig)) && local_ticked(fig) == 0);
    writecell({'Notes only: no parameter headers'}, 'source.xlsx', 'Sheet', 'Notes');
    local_send(fig, 'Generate', '');
    logText = local_log(fig);
    assert(contains(logText, '[WARNING]') && contains(logText, 'required headers not found'));
    assert(contains(logText, '[READ PARAMETERS]') && contains(logText, 'exported 25 parameter(s)'));
    assert(contains(logText, '27 parameter(s) written') && contains(logText, '[ADD] BusA.New35'));
    assert(contains(html.UserData.Log{end}, 'Finished successfully.'));
    output = fileread(fullfile(sandbox, 'arch', 'parameters.m'));
    assert(contains(output, 'pShared = Simulink.Parameter;'));
    assert(contains(output, 'pSafe = Simulink.Parameter;'));
    assert(~html.Data.Busy);
    drawnow; pause(1);
    exportapp(fig, fullfile(sandbox, 'gui-preview.png'));
    local_send(fig, 'Load', struct('path', ''));
    assert(isempty(local_rows(fig)) && isempty(html.Data.Sheets));
    clear figCleanup;

    summary = sync_bus_interfaces_from_excel('source.xlsx', dictionary, 'ModelA', 'export.xlsx', 'apply');
    assert(summary.Added == 34 && summary.Removed == 0 && summary.Updated == 24 && summary.Saved);
    dd = Simulink.dictionary.archdata.open(dictionary);
    bus = getInterface(dd, 'BusA');
    names = string({bus.Elements.Name});
    assert(any(names == 'Shared') && any(names == 'New35') && ~any(names == 'Old'));
    elem = getElement(bus, 'Keep01');
    assert(strcmp(elem.Type.DataType, 'double'));
    other = getInterface(dd, 'BusB');
    assert(isequal(string({other.Elements.Name}), "Safe"));
    close(dd);
    clear dictCleanup;

    % Direct reads must observe Apply immediately, without a workbook snapshot.
    [~, summary] = evalc('sync_bus_interfaces_from_excel(''source.xlsx'', dictionary, ''ModelA'', ''export.xlsx'', ''preview'')');
    assert(summary.ToAdd == 0 && summary.ToRemove == 0 && summary.MetadataMismatch == 0);
    assert(isempty(summary.Changes) && ~summary.Saved);
    for k = 2:26, source{k, 3} = 'uint8'; end
    writecell(source, 'source.xlsx', 'Sheet', 'ModelA');
    summary = sync_bus_interfaces_from_excel('source.xlsx', dictionary, 'ModelA', 'apply');
    assert(summary.Updated == 25 && summary.Added == 0 && summary.Removed == 0 && summary.Saved);
    [~, summary] = evalc('sync_bus_interfaces_from_excel(''source.xlsx'', dictionary, ''ModelA'', ''export.xlsx'', ''preview'')');
    assert(isempty(summary.Changes) && width(summary.Changes) == 5 && ~summary.Saved);

    config = rmfield(config, 'ExportXlsx'); % New configs need no exporter setting.
    config.ProjectRoot = sandbox; % Explicit root and absolute source/output paths.
    config.SourceXlsx = fullfile(sandbox, 'source.xlsx');
    config.ParametersFile = fullfile(sandbox, 'arch', 'absolute.m');
    local_write(configFile, jsonencode(config));
    fig = interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(varargin) true));
    figCleanup = onCleanup(@() delete(fig));
    local_send(fig, 'Generate', '');
    assert(isfile(config.ParametersFile));
    local_send(fig, 'Preview', '');
    assert(isempty(local_rows(fig)) && size(local_rows(fig), 2) == 6);
    clear figCleanup;
    config.SourceXlsx = 1;
    local_write(configFile, jsonencode(config));
    rejected = false;
    try
        interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(varargin) true));
    catch ME
        rejected = strcmp(ME.identifier, 'InterfaceTools:Config');
    end
    assert(rejected, 'Invalid config must fail before creating a GUI.');
    local_testDirectSnapshot(sandbox);
    local_testSelectedChanges(sandbox);
    local_testStatusRemoval(sandbox);
    local_testComparisonScope(sandbox);
    local_testPropertyUpdates(sandbox);
    local_testReviewedRegressions(sandbox);
    local_testSafetyRegressions(sandbox);
    local_testUsability(sandbox);
    local_testHeaderParity(sandbox, toolFolder);
    fprintf('PASS: CLI preview/apply, complete GUI preview, all-sheet parameters, config paths/validation.\n');
    fprintf('Synthetic fixtures and GUI screenshot: %s\n', sandbox);
end

function local_testDirectSnapshot(sandbox)
    referenceFile = fullfile(sandbox, 'reference.sldd');
    ref = Simulink.dictionary.archdata.create(referenceFile);
    refCleanup = onCleanup(@() local_close(ref));
    refBus = addDataInterface(ref, 'Referenced');
    addElement(refBus, 'Keep');
    save(ref);
    close(ref);

    file = fullfile(sandbox, 'direct.sldd');
    dd = Simulink.dictionary.archdata.create(file);
    cleanup = onCleanup(@() local_close(dd));
    addReference(dd, 'reference.sldd');
    inner = addDataInterface(dd, 'Inner');
    addElement(inner, 'Value');
    bus = addDataInterface(dd, 'Bus');
    elem = addElement(bus, 'Vector');
    elem.Type.DataType = 'single';
    elem.Dimensions = '[2 3]';
    elem.Type.Unit = 'm/s';
    elem.Description = 'Vehicle speed';
    elem = addElement(bus, 'Nested');
    elem.Type = inner;
    record = addStructType(dd, 'Record');
    elem = addElement(bus, 'Struct');
    elem.Type = record;
    alias = addAliasType(dd, 'Counter');
    alias.BaseType = 'uint8';
    elem = addElement(bus, 'Alias');
    elem.Type = alias;
    value = addValueType(dd, 'Speed');
    value.DataType = 'single';
    value.Unit = 'm/s';
    elem = addElement(bus, 'NamedValue');
    elem.Type = value;
    addDataInterface(dd, 'Empty');
    orphan = addDataInterface(dd, 'OnlyInSldd');
    addElement(orphan, 'Preserve');
    addServiceInterface(dd, 'Service');
    addPhysicalInterface(dd, 'Physical');
    save(dd);
    close(dd);
    design = Simulink.data.dictionary.open(file);
    section = getSection(design, 'Design Data');
    addEntry(section, 'DesignBus', Simulink.Bus);
    saveChanges(design);
    close(design);
    before = local_bytes(file);
    refBefore = local_bytes(referenceFile);

    source = fullfile(sandbox, 'direct.xlsx');
    rows = {'Bus', 'Element', 'DataType', 'Dim', 'Unit', 'Description', 'Status'; ...
        'Bus', 'Vector', 'single', '2x3', 'm/s', 'Vehicle speed', ''; ...
        'Bus', 'Nested', 'Bus: Inner', '1', '', '', ''; ...
        'Bus', 'Struct', 'Bus: Record', '1', '', '', ''; ...
        'Bus', 'Alias', 'Counter', '1', '', '', ''; ...
        'Bus', 'NamedValue', 'single', '1', 'm/s', '', ''; ...
        'Inner', 'Value', 'double', '1', '', '', ''; ...
        'Referenced', 'Keep', 'uint8', '1', '', '', ''; ...
        'Referenced', 'New', 'double', '1', '', '', 'Accept'; ...
        'NewBus', 'New', 'uint16', '2', '', '', 'Accept'};
    writecell(rows, source);
    [~, report] = evalc('sync_bus_interfaces_from_excel(source, file, "all", "preview")');
    assert(report.ToAdd == 2 && report.ToRemove == 0 && report.MetadataMismatch == 1);
    assert(report.OutOfScope == 0 && height(report.Interfaces) == 3);
    assert(~any(ismember({'Empty', 'OnlyInSldd'}, report.Interfaces.Name)));
    assert(~any(startsWith(report.Changes.Interface, 'OnlyInSldd.')));
    assert(~any(ismember({'Service', 'Physical', 'DesignBus'}, report.Interfaces.Name)));
    assert(report.Interfaces.Referenced(strcmp(report.Interfaces.Name, 'Referenced')));
    assert(~any(report.Selectable(startsWith(report.Changes.Interface, 'Referenced.'))));
    assert(isequal(before, local_bytes(file)) && isequal(refBefore, local_bytes(referenceFile)));
    report = sync_bus_interfaces_from_excel(source, file, 'all', 'apply');
    assert(report.Added == 1 && report.NewInterfaces == 1 && report.Removed == 0);
    assert(report.Saved && report.ReferencedSkipped == 2 && report.OutOfScope == 0);
    ref = Simulink.dictionary.archdata.open(referenceFile);
    assert(isequal(string({getInterface(ref, 'Referenced').Elements.Name}), "Keep"));
    assert(strcmp(getElement(getInterface(ref, 'Referenced'), 'Keep').Type.DataType, 'double'));
    assert(~isDirty(ref));
    close(ref);
    dd = Simulink.dictionary.archdata.open(file);
    assert(isscalar(getInterface(dd, 'OnlyInSldd').Elements));
    assert(ismember('Empty', getInterfaceNames(dd)));
    assert(strcmp(getElement(getInterface(dd, 'NewBus'), 'New').Type.DataType, 'uint16'));

    % Preview retains an already open dictionary and all unsaved user edits.
    bus = getInterface(dd, 'Bus');
    addElement(bus, 'UserUnsaved');
    [~, report] = evalc('sync_bus_interfaces_from_excel(source, file, "all", "preview")');
    assert(isDirty(dd) && ~any(strcmp(report.Changes.Interface, 'Bus.UserUnsaved')));
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', 'apply'), ...
        'InterfaceTools:DirtyDictionary');
    assert(isDirty(dd) && numel(getInterface(dd, 'Bus').Elements) == 6);
    discardChanges(dd);
    close(dd);

    % Native save/discard includes references; reject their pending edits too.
    ref = Simulink.dictionary.archdata.open(referenceFile);
    addElement(getInterface(ref, 'Referenced'), 'UserPending');
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', 'apply'), ...
        'InterfaceTools:DirtyDictionary');
    assert(isDirty(ref) && numel(getInterface(ref, 'Referenced').Elements) == 2);
    discardChanges(ref);
    close(ref);

    % A late API error must roll back earlier successful additions as well.
    before = local_bytes(file);
    rows(end+1, :) = {'Bus', 'AValid', 'double', '1', '', '', 'Accept'};
    rows(end+1, :) = {'Bus', 'ZInvalid', 'Bus: MissingType', '1', 'm/s', '', 'Accept'};
    writecell(rows, source);
    failed = false;
    try
        sync_bus_interfaces_from_excel(source, file, 'all', 'apply');
    catch
        failed = true;
    end
    assert(failed && isequal(before, local_bytes(file)));
    dd = Simulink.dictionary.archdata.open(file);
    assert(~any(strcmp({getInterface(dd, 'Bus').Elements.Name}, 'AValid')));
    close(dd);
    clear cleanup refCleanup;
    fprintf('PASS: direct inventory, typed elements, references, dirty edits, rollback, no exporter.\n');
end

function local_testSelectedChanges(sandbox)
    file = fullfile(sandbox, 'selected.sldd');
    dd = Simulink.dictionary.archdata.create(file);
    cleanup = onCleanup(@() local_close(dd));
    bus = addDataInterface(dd, 'Selected');
    addElement(bus, 'RemoveA');
    addElement(bus, 'RemoveB');
    addElement(bus, 'Keep');
    save(dd);
    close(dd);
    source = fullfile(sandbox, 'selected.xlsx');
    rows = {'Bus', 'Element', 'DataType', 'Status'; 'Selected', 'Keep', 'uint8', ''; ...
        'Selected', 'AddA', 'double', 'Accept'; 'Selected', 'AddB', 'single', 'Accept'; ...
        'Selected', 'RemoveA', '', 'remove'; 'Selected', 'RemoveB', '', 'remove'};
    writecell(rows, source);
    [~, report] = evalc('sync_bus_interfaces_from_excel(source, file, "all", "preview")');
    assert(report.ToAdd == 2 && report.ToRemove == 2 && report.MetadataMismatch == 1);
    chosen = ismember(report.Changes.Interface, {'Selected.AddA', 'Selected.RemoveA'});
    opts = struct('Mode', 'apply', 'SelectedChanges', report.Changes(chosen, :), ...
        'ExpectedSnapshot', {report.Snapshot});
    empty = opts;
    empty.SelectedChanges = report.Changes([], :);
    before = local_bytes(file);
    result = sync_bus_interfaces_from_excel(source, file, 'all', empty);
    assert(~result.Saved && isequal(before, local_bytes(file)));
    invalid = opts;
    invalid.SelectedChanges = report.Changes(strcmp(report.Changes.Action, 'PROPERTY_DIFF'), {'Action', 'Interface'});
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', invalid), ...
        'InterfaceTools:Selection');
    invalid.SelectedChanges = table({'ADD'}, {'OtherBus.New'}, 'VariableNames', {'Action', 'Interface'});
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', invalid), ...
        'InterfaceTools:Selection');
    % A changed type on a pending addition must invalidate an old selection.
    rows{3, 3} = 'uint16';
    writecell(rows, source);
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', opts), ...
        'InterfaceTools:StalePreview');
    assert(isequal(before, local_bytes(file)));
    rows{3, 3} = 'double';
    rows{3, 4} = 'not used';
    writecell(rows, source);
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', opts), ...
        'InterfaceTools:StalePreview');
    assert(isequal(before, local_bytes(file)));
    rows{3, 4} = 'Accept';
    writecell(rows, source);
    dd = Simulink.dictionary.archdata.open(file);
    element = getElement(getInterface(dd, 'Selected'), 'Keep');
    element.Type.DataType = 'single';
    save(dd);
    close(dd);
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', opts), ...
        'InterfaceTools:StalePreview');
    dd = Simulink.dictionary.archdata.open(file);
    element = getElement(getInterface(dd, 'Selected'), 'Keep');
    element.Type.DataType = 'double';
    save(dd);
    close(dd);
    result = sync_bus_interfaces_from_excel(source, file, 'all', opts);
    assert(result.Added == 1 && result.Removed == 1 && result.Saved);
    dd = Simulink.dictionary.archdata.open(file);
    names = string({getInterface(dd, 'Selected').Elements.Name});
    assert(all(ismember(["Keep", "AddA", "RemoveB"], names)));
    assert(~any(ismember(["AddB", "RemoveA"], names)));
    assert(strcmp(getElement(getInterface(dd, 'Selected'), 'Keep').Type.DataType, 'double'));
    close(dd);
    % An Excel bus absent from SLDD yields additions and a typed empty inventory.
    missing = fullfile(sandbox, 'missing.xlsx');
    writecell({'Bus', 'Element', 'DataType', 'Status'; 'NewBus', 'New', 'double', 'Accept'}, missing);
    [~, report] = evalc('sync_bus_interfaces_from_excel(missing, file, "all", "preview")');
    assert(report.ToAdd == 1 && isempty(report.Interfaces));
    clear cleanup;
    fprintf('PASS: selected changes, empty/invalid selections, stale preview, Excel-only scope.\n');
end

function local_testStatusRemoval(sandbox)
    file = fullfile(sandbox, 'status.sldd');
    dd = Simulink.dictionary.archdata.create(file);
    cleanup = onCleanup(@() local_close(dd));
    bus = addDataInterface(dd, 'StatusBus');
    names = {'AbsentFromExcel', 'Blank', 'Accepted', 'OtherStatus', 'Marked', 'Unchecked'};
    for k = 1:numel(names), addElement(bus, names{k}); end
    save(dd);
    close(dd);
    source = fullfile(sandbox, 'status.xlsx');
    rows = {'Bus', 'Element', 'Status'; 'StatusBus', 'Blank', ''; ...
        'StatusBus', 'Accepted', 'Accept'; 'StatusBus', 'OtherStatus', 'removed'; ...
        'StatusBus', 'Marked', ' ReMoVe '; 'StatusBus', 'Unchecked', 'remove'; ...
        'StatusBus', 'NotPresent', 'remove'; 'MissingBus', 'MissingElement', 'remove'};
    writecell(rows, source, 'Sheet', 'Selected');
    before = local_bytes(file);
    [~, preview] = evalc('sync_bus_interfaces_from_excel(source, file, "all", "preview")');
    assert(preview.ToAdd == 0 && preview.ToRemove == 2 && preview.MetadataMismatch == 0);
    assert(all(strcmp(preview.Changes.Action, 'REMOVE')));
    assert(all(ismember(preview.Changes.Interface, {'StatusBus.Marked', 'StatusBus.Unchecked'})));
    chosen = strcmp(preview.Changes.Interface, 'StatusBus.Marked');
    opts = struct('Mode', 'apply', 'SelectedChanges', preview.Changes(chosen, :), ...
        'ExpectedSnapshot', {preview.Snapshot});
    rows{5, 3} = '';
    writecell(rows, source, 'Sheet', 'Selected');
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', opts), ...
        'InterfaceTools:StalePreview');
    assert(isequal(before, local_bytes(file)));
    rows{5, 3} = ' ReMoVe ';
    writecell(rows, source, 'Sheet', 'Selected');
    result = sync_bus_interfaces_from_excel(source, file, 'all', opts);
    assert(result.Removed == 1 && result.Added == 0 && result.Saved);
    dd = Simulink.dictionary.archdata.open(file);
    remaining = string({getInterface(dd, 'StatusBus').Elements.Name});
    assert(~any(remaining == 'Marked') && all(ismember(string(names(~strcmp(names, 'Marked'))), remaining)));
    assert(~any(strcmp(getInterfaceNames(dd), 'MissingBus')));
    close(dd);
    [~, after] = evalc('sync_bus_interfaces_from_excel(source, file, "all", "preview")');
    assert(after.ToAdd == 0 && after.ToRemove == 1);
    % A conflicting keep row in another sheet must prevent deletion.
    writecell({'Bus', 'Element', 'Status'; 'StatusBus', 'Unchecked', 'Accept'}, ...
        source, 'Sheet', 'Shared');
    before = local_bytes(file);
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'Selected', 'apply'), ...
        'InterfaceTools:SourceConflict');
    assert(isequal(before, local_bytes(file)));
    % Workbooks without Status never infer deletions from absent elements.
    noStatus = fullfile(sandbox, 'no-status.xlsx');
    writecell({'Bus', 'Element'; 'StatusBus', 'Blank'; 'MissingBus', 'New'}, noStatus);
    result = sync_bus_interfaces_from_excel(noStatus, file, 'all', 'apply');
    assert(result.ToAdd == 0 && result.ToRemove == 0 && ~result.Saved && isequal(before, local_bytes(file)));
    writecell({'Bus', 'Element', 'DataType', 'Status', 'Status'; ...
        'MissingBus', 'New', 'double', 'Accept', 'not used'}, noStatus, 'Sheet', 'Ambiguous');
    local_expectError(@() sync_bus_interfaces_from_excel(noStatus, file, 'all', 'apply'), ...
        'InterfaceTools:AmbiguousElementStatus');
    assert(isequal(before, local_bytes(file)));
    clear cleanup;
    fprintf('PASS: explicit remove Status, missing Status, stale Status, shared conflicts, selected deletion.\n');
end

function local_testComparisonScope(sandbox)
    file = fullfile(sandbox, 'scope.sldd');
    dd = Simulink.dictionary.archdata.create(file);
    cleanup = onCleanup(@() local_close(dd));
    bus = addDataInterface(dd, 'Valid');
    addElement(bus, 'Keep');
    addElement(bus, 'Old');
    addServiceInterface(dd, 'Service');
    addPhysicalInterface(dd, 'Physical');
    save(dd);
    close(dd);
    source = fullfile(sandbox, 'scope.xlsx');
    header = {'Bus', 'Element', 'DataType', 'Status'};
    % The unselected sheet is first: scope must not depend on workbook order.
    writecell([header; {'Ignored', 'Value', 'double', 'Accept'; ...
        'Ignored', 'Value', 'single', 'remove'; 'Valid', 'Keep', 'double', ''; ...
        'Valid', 'New', 'double', 'Accept'}], ...
        source, 'Sheet', 'Unselected');
    selected = [header; {'Valid', 'New', 'double', 'not used'; 'Valid', 'Old', '', 'remove'; ...
        'Service', 'Value', 'double', ''; 'Service', 'Value', '', 'remove'; ...
        'Physical', 'Value', 'double', ''}];
    writecell(selected, source, 'Sheet', 'Selected');
    before = local_bytes(file);
    preview = sync_bus_interfaces_from_excel(source, file, 'Selected', 'preview');
    assert(preview.ToAdd == 1 && preview.ToRemove == 1 && preview.MetadataMismatch == 0);
    assert(preview.Buses == 1 && preview.OutOfScope == 2);
    assert(all(startsWith(preview.Changes.Interface, 'Valid.')) && all(preview.Selectable));
    assert(isequal(before, local_bytes(file)));
    scopedOptions = struct('IncludeSharedSheets', false);
    scoped = sync_bus_interfaces_from_excel(source, file, 'Selected', scopedOptions);
    assert(scoped.ToAdd == 0 && scoped.ToRemove == 1 && scoped.MetadataMismatch == 0);
    assert(isequal(scoped.Changes.Interface, {'Valid.Old'}));
    config = jsondecode(fileread(fullfile(fileparts(mfilename('fullpath')), ...
        '..', 'tools', 'interface_tools', 'interface_tools_config.json')));
    config.SourceXlsx = source;
    config.ProjectRoot = sandbox;
    config.SlddFile = file;
    config.ParametersFile = fullfile(sandbox, 'scope-parameters.m');
    configFile = fullfile(sandbox, 'scope-config.json');
    local_write(configFile, jsonencode(config));
    fig = interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(varargin) true));
    figCleanup = onCleanup(@() delete(fig));
    local_send(fig, 'Sheets', struct('names', {{'Selected'}}));
    local_send(fig, 'Preview', '');
    shown = local_rows(fig);
    assert(isequal(shown(:, 2:end), table2cell(scoped.Changes)));
    local_tick(fig, 1:size(local_rows(fig), 1), true);
    shown = local_rows(fig);
    assert(all(cell2mat(shown(:, 1))));
    clear figCleanup;
    opts = struct('Mode', 'apply', 'SelectedChanges', preview.Changes, ...
        'ExpectedSnapshot', {preview.Snapshot});
    result = sync_bus_interfaces_from_excel(source, file, 'Selected', opts);
    assert(result.Added == 1 && result.Removed == 1 && result.Saved);
    dd = Simulink.dictionary.archdata.open(file);
    assert(isequal(sort(string({getInterface(dd, 'Valid').Elements.Name})), ["Keep", "New"]));
    assert(isa(getInterface(dd, 'Service'), 'Simulink.dictionary.archdata.ServiceInterface'));
    assert(isa(getInterface(dd, 'Physical'), 'Simulink.dictionary.archdata.PhysicalInterface'));
    close(dd);
    % Legacy apply-all also ignores unsupported types instead of aborting a batch.
    selected(end+1, :) = {'Valid', 'Next', 'single', 'Accept'};
    writecell(selected, source, 'Sheet', 'Selected');
    result = sync_bus_interfaces_from_excel(source, file, 'Selected', 'apply');
    assert(result.Added == 1 && result.Saved);
    % Still reject conflicts for compared buses, including an earlier shared sheet.
    writecell([header; {'Valid', 'Keep', 'double', 'remove'}], source, 'Sheet', 'Unselected');
    selected(end+1, :) = {'Valid', 'Keep', 'double', 'Accept'};
    writecell(selected, source, 'Sheet', 'Selected');
    before = local_bytes(file);
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'Selected', 'apply'), ...
        'InterfaceTools:SourceConflict');
    assert(isequal(before, local_bytes(file)));
    clear cleanup;
    fprintf('PASS: non-data interfaces excluded, out-of-scope conflicts ignored, shared scope protected.\n');
end

function local_testPropertyUpdates(sandbox)
    reference = fullfile(sandbox, 'propertyReference.sldd');
    ref = Simulink.dictionary.archdata.create(reference);
    refCleanup = onCleanup(@() local_close(ref));
    sharedRef = addValueType(ref, 'SharedRef');
    sharedRef.Unit = 'm/s';
    refBus = addDataInterface(ref, 'RefConsumer');
    refElem = addElement(refBus, 'Keep');
    refElem.Type = sharedRef;
    save(ref);
    close(ref);
    file = fullfile(sandbox, 'properties.sldd');
    dd = Simulink.dictionary.archdata.create(file);
    cleanup = onCleanup(@() local_close(dd));
    addReference(dd, 'propertyReference.sldd');
    bus = addDataInterface(dd, 'Properties');
    elem = addElement(bus, 'APlain');
    elem.Type.Unit = 'm/s';
    elem.Description = 'Old plain';
    value = addValueType(dd, 'Shared');
    value.Unit = 'm/s';
    value.Minimum = '-10';
    value.Maximum = '100';
    value.Description = 'Old shared';
    for name = {'Named', 'Peer'}
        elem = addElement(bus, name{1});
        elem.Type = value;
    end
    elem = addElement(bus, 'NamedRef');
    elem.Type = getDataType(dd, 'SharedRef');
    alias = addAliasType(dd, 'Counter');
    alias.BaseType = 'uint8';
    elem = addElement(bus, 'Alias');
    elem.Type = alias;
    inner = addDataInterface(dd, 'Inner');
    elem = addElement(bus, 'Nested');
    elem.Type = inner;
    save(dd);
    close(dd);
    source = fullfile(sandbox, 'properties.xlsx');
    rows = {'Bus', 'Element', 'DataType', 'Dim', 'Unit', 'Description'; ...
        'Properties', 'APlain', 'single', '2x3', 'km/h', 'New plain'; ...
        'Properties', 'Named', 'single', '2', 'km/h', 'New named'; ...
        'Properties', 'NamedRef', 'single', '2', 'km/h', 'New ref'; ...
        'Properties', 'Alias', 'uint16', '2', '', 'New alias'; ...
        'Properties', 'Nested', 'double', '2', '', 'New nested'};
    writecell(rows, source);
    before = local_bytes(file);
    refBefore = local_bytes(reference);
    preview = sync_bus_interfaces_from_excel(source, file, 'all', 'preview');
    assert(preview.ToAdd == 0 && preview.ToRemove == 0 && preview.MetadataMismatch > 4);
    assert(all(preview.Selectable) && isequal(before, local_bytes(file)));
    selected = strcmp(preview.Changes.Interface, 'Properties.APlain') & strcmp(preview.Changes.Property, 'unit');
    opts = struct('Mode', 'apply', 'SelectedChanges', preview.Changes(selected, :), ...
        'ExpectedSnapshot', {preview.Snapshot});
    invalid = opts;
    invalid.SelectedChanges.Property{1} = 'unknown';
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', invalid), 'InterfaceTools:Selection');
    rows{2, 5} = 'm';
    writecell(rows, source);
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', opts), 'InterfaceTools:StalePreview');
    rows{2, 5} = 'km/h';
    writecell(rows, source);
    result = sync_bus_interfaces_from_excel(source, file, 'all', opts);
    assert(result.Updated == 1 && result.SelectedUpdate == 1 && result.Saved);
    dd = Simulink.dictionary.archdata.open(file);
    elem = getElement(getInterface(dd, 'Properties'), 'APlain');
    assert(strcmp(elem.Type.Unit, 'km/h') && strcmp(elem.Type.DataType, 'double'));
    assert(strcmp(elem.Dimensions, '1') && strcmp(elem.Description, 'Old plain'));
    close(dd);
    % Description-only updates on named types must be effective and isolated.
    preview = sync_bus_interfaces_from_excel(source, file, 'all', 'preview');
    selected = strcmp(preview.Changes.Interface, 'Properties.Named') & strcmp(preview.Changes.Property, 'description');
    opts.SelectedChanges = preview.Changes(selected, :);
    opts.ExpectedSnapshot = preview.Snapshot;
    result = sync_bus_interfaces_from_excel(source, file, 'all', opts);
    assert(result.Updated == 1);
    dd = Simulink.dictionary.archdata.open(file);
    elem = getElement(getInterface(dd, 'Properties'), 'Named');
    assert(strcmp(elem.Description, 'New named') && strcmp(elem.Type.DataType, 'double'));
    assert(strcmp(elem.Type.Unit, 'm/s') && strcmp(elem.Dimensions, '1'));
    assert(strcmp(elem.Type.Minimum, '-10') && strcmp(elem.Type.Maximum, '100'));
    assert(strcmp(getElement(getInterface(dd, 'Properties'), 'Peer').Description, 'Old shared'));
    close(dd);
    % An error after the first property write must discard the whole transaction.
    preview = sync_bus_interfaces_from_excel(source, file, 'all', 'preview');
    opts.SelectedChanges = preview.Changes;
    opts.ExpectedSnapshot = preview.Snapshot;
    opts.LogFcn = @local_failAfterProperty;
    before = local_bytes(file);
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', opts), 'InterfaceTools:TestFailure');
    assert(isequal(before, local_bytes(file)) && isequal(refBefore, local_bytes(reference)));
    opts.LogFcn = @(message) local_failAfterProperty(message, 'Properties.Named');
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'all', opts), 'InterfaceTools:TestFailure');
    assert(isequal(before, local_bytes(file)) && isequal(refBefore, local_bytes(reference)));
    % Apply a properties-only plan through the GUI, then verify the refresh is empty.
    config = jsondecode(fileread(fullfile(fileparts(mfilename('fullpath')), ...
        '..', 'tools', 'interface_tools', 'interface_tools_config.json')));
    config.SourceXlsx = source;
    config.ProjectRoot = sandbox;
    config.SlddFile = file;
    config.ParametersFile = fullfile(sandbox, 'property-parameters.m');
    configFile = fullfile(sandbox, 'property-config.json');
    local_write(configFile, jsonencode(config));
    fig = interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(varargin) true));
    figCleanup = onCleanup(@() delete(fig));
    local_send(fig, 'Preview', '');
    assert(size(local_rows(fig), 1) == preview.MetadataMismatch);
    shown = local_rows(fig);
    assert(all(strcmp(shown(:, 2), 'PROPERTY_DIFF')));
    local_tick(fig, 1:size(local_rows(fig), 1), true);
    drawnow; pause(1);
    exportapp(fig, fullfile(sandbox, 'gui-property-updates.png'));
    assert(local_ticked(fig) > 0);
    local_apply(fig);
    assert(isempty(local_rows(fig)) && local_ticked(fig) == 0);
    clear figCleanup;
    after = sync_bus_interfaces_from_excel(source, file, 'all', 'preview');
    assert(isempty(after.Changes) && ~after.Saved);
    dd = Simulink.dictionary.archdata.open(file);
    bus = getInterface(dd, 'Properties');
    assert(strcmp(getElement(bus, 'APlain').Dimensions, '[2 3]'));
    assert(strcmp(getElement(bus, 'Named').Type.Minimum, '-10'));
    assert(strcmp(getElement(bus, 'Peer').Type.DataType, 'double'));
    assert(strcmp(getElement(bus, 'Peer').Type.Unit, 'm/s'));
    assert(strcmp(getDataType(dd, 'Shared').Description, 'Old shared'));
    assert(strcmp(getDataType(dd, 'Counter').BaseType, 'uint8'));
    close(dd);
    % Native save can rewrite reference bookkeeping when a type use is detached.
    % Its definitions and elements must remain unchanged and clean.
    ref = Simulink.dictionary.archdata.open(reference);
    sharedRef = getDataType(ref, 'SharedRef');
    assert(strcmp(sharedRef.DataType, 'double') && strcmp(sharedRef.Unit, 'm/s'));
    assert(strcmp(sharedRef.Dimensions, '1') && isempty(sharedRef.Description) && ~isDirty(ref));
    refElem = getElement(getInterface(ref, 'RefConsumer'), 'Keep');
    assert(strcmp(refElem.Type.Name, 'SharedRef') && strcmp(refElem.Type.DataType, 'double'));
    assert(strcmp(refElem.Type.Unit, 'm/s') && strcmp(refElem.Dimensions, '1'));
    close(ref);
    % Cross-sheet metadata conflicts must not silently choose one value to write.
    writecell([rows(1, :); {'Properties', 'APlain', 'single', '2x3', 'm/s', 'New plain'}], ...
        source, 'Sheet', 'Shared');
    before = local_bytes(file);
    local_expectError(@() sync_bus_interfaces_from_excel(source, file, 'Sheet1', 'apply'), ...
        'InterfaceTools:SourceConflict');
    assert(isequal(before, local_bytes(file)));
    clear cleanup refCleanup;
    fprintf('PASS: property-only CLI/GUI, per-property selection, named/reference types, stale preview, rollback.\n');
end

function local_testReviewedRegressions(sandbox)
    source = fullfile(sandbox, 'review-parameters.xlsx');
    output = fullfile(sandbox, 'reviewParameters.m');
    description = sprintf('First line: 100%% \\path\nSecond ''quoted'' line');
    rows = {'Status', 'Parameter', 'Value', 'DataType', 'Element'; ...
        'accept', 'reviewParameter', 99, 'double', 'Duplicate with lowercase status'; ...
        'Accept', 'reviewParameter', '1,000', 'double', description; ...
        ' Accept ', 'pPadded', 2, 'double', 'Padded status'; ...
        'Reject', 'pRejected', 3, 'double', 'Rejected status'; ...
        'not used', 'pNotUsed', 5, 'double', 'Unused parameter'; ...
        '', 'pBlank', 4, 'double', 'Blank status'};
    writecell(rows, source);
    generate_simulink_parameters(source, output);
    clear reviewParameters;
    run(output);
    assert(reviewParameter.Value == 1000 && strcmp(reviewParameter.Description, description));
    assert(~contains(fileread(output), {'pPadded', 'pRejected', 'pNotUsed', 'pBlank'}));
    rows{3, 3} = '2,000';
    writecell(rows, source);
    generate_simulink_parameters(source, output);
    % Same-size rewrites within one second can retain MATLAB's script cache.
    assert(contains(fileread(output), 'reviewParameter.Value = 2000;'));
    clear reviewParameters;
    run(output);
    assert(reviewParameter.Value == 2000 && strcmp(reviewParameter.Description, description));
    original = local_bytes(output);
    existingFiles = dir(fullfile(sandbox, '*.m'));
    opts = struct('LogFcn', @local_failParameterRead);
    local_expectError(@() generate_simulink_parameters(source, output, 'all', opts), ...
        'InterfaceTools:TestFailure');
    assert(isequal(original, local_bytes(output)), 'Failed generation overwrote the old output.');
    writecell({'Status', 'Status', 'Parameter', 'Value', 'DataType', 'Element'; ...
        'Accept', 'not used', 'pAmbiguous', 5, 'double', 'Conflicting statuses'}, ...
        source, 'Sheet', 'Ambiguous');
    local_expectError(@() generate_simulink_parameters(source, output), ...
        'InterfaceTools:AmbiguousParameterStatus');
    assert(isequal(original, local_bytes(output)), 'Ambiguous Status overwrote the old output.');
    afterFiles = dir(fullfile(sandbox, '*.m'));
    assert(isequal({existingFiles.name}, {afterFiles.name}), 'Temporary parameter file leaked.');

    dictionary = fullfile(sandbox, 'reviewScope.sldd');
    dd = Simulink.dictionary.archdata.create(dictionary);
    save(dd);
    close(dd);
    workbook = fullfile(sandbox, 'review-scope.xlsx');
    header = {'Bus', 'Element', 'DataType', 'Status', 'Parameter', 'Value'};
    writecell([header; {'VisibleBus', 'V', 'double', 'Accept', 'reviewParameter', '1,000'; ...
        'VisibleBus', 'Unused', 'double', 'not used', 'pUnused', 6; ...
        'VisibleBus', 'Padded', 'double', ' Accept ', 'pPadded', 7; ...
        'VisibleBus', 'Lowercase', 'double', 'accept', 'pLowercase', 8; ...
        'OtherBus', 'Blank', 'double', '', 'pBlank', 9}], ...
        workbook, 'Sheet', 'All');
    writecell([header; {'HiddenBus', 'H', 'double', 'Accept', 'pOtherSheet', 8; ...
        'HiddenBus', 'I', 'double', 'ACCEPT', 'pUppercase', 9; ...
        'HiddenBus', 'J', 'double', ' Accept ', 'pWidePadded', 10; ...
        'HiddenBus', 'K', 'double', 'not used', 'pWideNotUsed', 11; ...
        'HiddenBus', 'L', 'double', '', 'pWideBlank', 12; ...
        'VisibleBus', 'UnselectedOnly', 'double', 'Accept', '', ''}], ...
        workbook, 'Sheet', 'Wide', 'Range', 'BA35');
    wide = sync_bus_interfaces_from_excel(workbook, dictionary, 'Wide', 'preview');
    assert(wide.ToAdd == 3 && ...
        isequal(wide.Changes.Interface, {'HiddenBus.H'; 'VisibleBus.UnselectedOnly'; 'VisibleBus.V'}));
    config = jsondecode(fileread(fullfile(fileparts(mfilename('fullpath')), ...
        '..', 'tools', 'interface_tools', 'interface_tools_config.json')));
    config.SourceXlsx = workbook;
    config.ProjectRoot = sandbox;
    config.SlddFile = dictionary;
    config.ParametersFile = fullfile(sandbox, 'reviewGuiParameters.m');
    configFile = fullfile(sandbox, 'review-config.json');
    local_write(configFile, jsonencode(config));
    fig = interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(varargin) true));
    figCleanup = onCleanup(@() delete(fig));
    assert(strcmp(fig.Name, 'Interface Tools'));
    assert(isequal(sort(string(findall(fig, 'Tag', 'InterfaceView').Data.Sheets)), ["All", "Wide"]));
    local_send(fig, 'Sheets', struct('names', {{'All'}}));
    local_send(fig, 'Preview', '');
    shown = local_rows(fig);
    assert(isequal(shown(:, 3), {'VisibleBus.V'}));
    local_tick(fig, 1:size(local_rows(fig), 1), true);
    closeTimer = timer('ExecutionMode', 'fixedSpacing', 'Period', 0.01, ...
        'TimerFcn', @(clock, ~) local_attemptBusyClose(clock, fig));
    timerCleanup = onCleanup(@() delete(closeTimer));
    start(closeTimer);
    local_apply(fig);
    assert(isvalid(fig) && getappdata(fig, 'ReviewCloseAttempted'));
    assert(isappdata(fig, 'BusyRequestsIgnored'));
    assert(isempty(local_rows(fig)) && local_ticked(fig) == 0);
    clear timerCleanup;
    sheetReads = regexp(local_log(fig), '\[READ XLSX\][^\r\n]+', 'match');
    assert(isequal(sheetReads, repmat({'[READ XLSX] 1/1: All'}, 1, 3)), ...
        'Preview, Apply, and the refreshed preview must read only the selected sheet.');
    dd = Simulink.dictionary.archdata.open(dictionary);
    assert(isequal(getInterfaceNames(dd), {'VisibleBus'}));
    assert(isequal({getInterface(dd, 'VisibleBus').Elements.Name}, {'V'}));
    close(dd);
    local_send(fig, 'Generate', '');
    run(config.ParametersFile);
    assert(reviewParameter.Value == 1000 && pOtherSheet.Value == 8);
    assert(~contains(fileread(config.ParametersFile), ...
        {'pUppercase', 'pWidePadded', 'pWideNotUsed', 'pWideBlank'}));
    setappdata(fig, 'ReviewCloseAttempted', false);
    closeTimer = timer('ExecutionMode', 'fixedSpacing', 'Period', 0.01, ...
        'TimerFcn', @(clock, ~) local_attemptBusyClose(clock, fig));
    timerCleanup = onCleanup(@() delete(closeTimer));
    start(closeTimer);
    local_send(fig, 'Load', struct('path', workbook));
    assert(isvalid(fig) && getappdata(fig, 'ReviewCloseAttempted'));
    clear timerCleanup;
    close(fig);
    assert(~isvalid(fig), 'Idle GUI must close normally.');
    clear figCleanup;
    fprintf('PASS: numeric/description generation, output preservation, wide sheets, GUI scope/busy close.\n');
end

function local_testSafetyRegressions(sandbox)
    header = {'Status', 'Parameter', 'Value', 'DataType', 'Element'};
    folder = fullfile(sandbox, 'safety');
    mkdir(folder);
    source = fullfile(folder, 'values.xlsx');
    output = fullfile(folder, 'safetyParameters.m');
    values = {'sComma', '1,5'; 'sLeadingZero', '0,125'; 'sComplex', '1+2i'; 'Simulink', '3'; ...
        'sprintf', '4'; 'sGrouped', '1,234,567.5'; 'sExponent', '-2.5e-3'; 'sNumeric', 1e20; 'sDot', '.5'};
    rows = [repmat({'Accept'}, size(values, 1), 1), values, ...
        repmat({'double', 'text'}, size(values, 1), 1)];
    writecell([header; rows], source, 'Sheet', 'Evil');
    result = generate_simulink_parameters(source, output);
    assert(result.Exported == 4 && result.Warnings == 5);
    run(output);
    assert(sGrouped.Value == 1234567.5 && sExponent.Value == -2.5e-3);
    assert(sNumeric.Value == 1e20 && sDot.Value == 0.5);
    text = fileread(output);
    assert(~contains(text, folder) && ~contains(text, 'Generated at'));
    generate_simulink_parameters(source, output);
    assert(strcmp(text, fileread(output)), 'Equal input must give equal output.');

    % Text from a crafted sheet name must never become code.
    package = fullfile(folder, 'package');
    unzip(source, package);
    part = fullfile(package, 'xl', 'workbook.xml');
    local_write(part, strrep(fileread(part), 'name="Evil"', 'name="Evil&#10;error(1);%"'));
    items = dir(package);
    items = {items(~ismember({items.name}, {'.', '..'})).name};
    zip(fullfile(folder, 'crafted.zip'), items, package);
    crafted = fullfile(folder, 'crafted.xlsx');
    movefile(fullfile(folder, 'crafted.zip'), crafted);
    names = sheetnames(crafted);
    assert(contains(names(1), newline), 'Fixture must contain a line break.');
    generate_simulink_parameters(crafted, output);
    assert(isempty(regexp(fileread(output), '^error\(1\)', 'once', 'lineanchors')));

    % A parameter sheet with a misspelled header must be reported.
    broken = fullfile(folder, 'broken.xlsx');
    writecell([header; {'Accept', 'sGood', 1, 'double', 'e'}], broken, 'Sheet', 'Good');
    writecell({'Status', 'Parameter', 'Value', 'DataTyp', 'Element'}, broken, 'Sheet', 'Broken');
    writecell({'Notes'}, broken, 'Sheet', 'Notes');
    result = generate_simulink_parameters(broken, output);
    assert(result.Exported == 1 && result.Warnings == 1);

    % A wrong workbook must not replace a good output.
    before = local_bytes(output);
    wrong = fullfile(folder, 'wrong.xlsx');
    writecell({'x', 'y'}, wrong);
    local_expectError(@() generate_simulink_parameters(wrong, output), 'InterfaceTools:NoParameters');
    local_expectError(@() generate_simulink_parameters(source, fullfile(folder, 'p.txt')), ...
        'InterfaceTools:ParameterOutput');
    assert(isequal(before, local_bytes(output)));

    % Omitted or misspelled modes must not edit the dictionary.
    dictionary = fullfile(folder, 'safety.sldd');
    dd = Simulink.dictionary.archdata.create(dictionary);
    bus = addDataInterface(dd, 'SafeBus');
    addElement(bus, 'Old');
    addElement(bus, 'Keep');
    save(dd);
    close(dd);
    before = local_bytes(dictionary);
    workbook = fullfile(folder, 'sync.xlsx');
    busHeader = {'Bus', 'Element', 'DataType', 'Status'};
    writecell([busHeader; {'SafeBus', 'Old', '', 'remove'; 'SafeBus', 'New', 'single', 'Accept'}], workbook);
    modes = {{}, {'all'}, {'all', 'previw'}, {'all', 'export.xlsx'}};
    for k = 1:numel(modes)
        summary = sync_bus_interfaces_from_excel(workbook, dictionary, modes{k}{:});
        assert(~summary.Saved && summary.ToRemove == 1 && summary.ToAdd == 1);
    end
    assert(isequal(before, local_bytes(dictionary)));

    % A missing named type must roll back instead of saving an unreadable element.
    bad = fullfile(folder, 'bad.xlsx');
    writecell([busHeader; {'SafeBus', 'Bad', 'Bus: Missing', 'Accept'; ...
        'SafeBus', 'AGood', 'double', 'Accept'; 'SafeBus', 'Old', '', 'remove'}], bad);
    local_expectError(@() sync_bus_interfaces_from_excel(bad, dictionary, 'all', 'apply'), ...
        'InterfaceTools:InvalidType');
    summary = sync_bus_interfaces_from_excel(workbook, dictionary, 'all', 'preview');
    assert(height(summary.Changes) == 2 && isequal(before, local_bytes(dictionary)));

    % A type may refer to a bus created later in the same Apply.
    later = fullfile(folder, 'later.sldd');
    dd = Simulink.dictionary.archdata.create(later);
    save(dd);
    close(dd);
    forward = fullfile(folder, 'forward.xlsx');
    writecell([busHeader; {'ABus', 'X', 'Bus: ZBus', 'Accept'; 'ZBus', 'Y', 'double', 'Accept'}], forward);
    summary = sync_bus_interfaces_from_excel(forward, later, 'all', 'apply');
    assert(summary.Saved && summary.Added == 2);
    summary = sync_bus_interfaces_from_excel(forward, later, 'all', 'preview');
    assert(isempty(summary.Changes));

    % GUI: filters keep ticks, and a declined confirmation edits nothing.
    config = struct('SourceXlsx', workbook, 'ProjectRoot', folder, 'ProjectFolderName', 'project', ...
        'ArchitectureFolder', 'arch', 'SlddFile', dictionary, 'ParametersFile', output);
    configFile = fullfile(folder, 'config.json');
    local_write(configFile, jsonencode(config));
    dialog = containers.Map({'accept', 'message'}, {false, ''});
    fig = interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(message, ~) local_answer(dialog, message)));
    figCleanup = onCleanup(@() delete(fig));
    html = findall(fig, 'Tag', 'InterfaceView');
    local_send(fig, 'Preview', '');
    shown = local_rows(fig);
    removal = find(strcmp(shown(:, 3), 'SafeBus.Old'));
    addition = find(strcmp(shown(:, 3), 'SafeBus.New'));
    local_tick(fig, removal, true);
    dialog('message') = '';
    local_send(fig, 'Apply', struct('revision', html.UserData.Revision - 1, 'hidden', 0));
    assert(isempty(dialog('message')), 'An outdated Apply must be rejected before the question.');
    logCount = numel(html.UserData.Log);
    local_send(fig, 'Ready', '');
    assert(numel(html.UserData.Log) == logCount && local_ticked(fig) == 1, 'Ready must not lose state.');
    local_send(fig, 'Apply', struct('revision', html.UserData.Revision, 'hidden', 1));
    assert(contains(dialog('message'), 'SafeBus.Old') && contains(dialog('message'), 'hidden'));
    assert(isequal(before, local_bytes(dictionary)), 'A declined Apply changed the dictionary.');
    local_tick(fig, 1:size(shown, 1), false);
    assert(~any(cell2mat(html.Data.Chosen)));

    % Malformed, out-of-range and outdated requests must change nothing.
    revision = html.UserData.Revision;
    ignored = {'Tick', struct('revision', revision, 'rows', 99, 'value', true); ...
        'Tick', struct('revision', revision, 'rows', 0, 'value', true); ...
        'Tick', struct('revision', revision, 'rows', 1.5, 'value', true); ...
        'Tick', struct('revision', revision, 'rows', 'x', 'value', true); ...
        'Tick', struct('revision', revision, 'rows', 1, 'value', 'yes'); ...
        'Tick', struct('revision', revision - 1, 'rows', 1, 'value', true); ...
        'Tick', struct('revision', revision); 'Tick', ''; 'Apply', ''; 'Load', 5; ...
        'Sheets', struct('names', 5); 'Unknown', 'x'};
    for k = 1:size(ignored, 1)
        local_send(fig, ignored{k, :});
    end
    assert(~any(cell2mat(html.Data.Chosen)) && html.UserData.Revision == revision);
    assert(strcmp(html.Data.Source, workbook) && isequal(html.Data.Sheets, html.Data.SelectedSheets));
    local_send(fig, 'Sheets', struct('names', {{'Missing sheet'}}));
    assert(isempty(html.Data.SelectedSheets) && isempty(local_rows(fig)));
    local_send(fig, 'Sheet', struct('name', html.Data.Sheets{1}, 'value', true));
    assert(isequal(html.Data.SelectedSheets, html.Data.Sheets));
    local_send(fig, 'Sheet', struct('name', html.Data.Sheets{1}, 'value', false));
    assert(isempty(html.Data.SelectedSheets));
    local_send(fig, 'Sheets', struct('names', {html.Data.Sheets}));
    local_send(fig, 'Preview', '');
    local_tick(fig, addition, true);
    fig.Position(3:4) = [1180 920];
    drawnow;
    pause(1);
    exportapp(fig, fullfile(sandbox, 'gui-filter.png'));
    dialog('accept') = true;
    local_send(fig, 'Apply', struct('revision', html.UserData.Revision, 'hidden', 0));
    dd = Simulink.dictionary.archdata.open(dictionary);
    assert(isequal({getInterface(dd, 'SafeBus').Elements.Name}, {'Old', 'Keep', 'New'}));
    close(dd);

    clear figCleanup;
    addpath(folder); % Let the parent find its reference.

    % Rows of a referenced dictionary must never be ticked.
    parent = fullfile(folder, 'parent.sldd');
    dd = Simulink.dictionary.archdata.create(parent);
    addReference(dd, 'safety.sldd');
    save(dd);
    close(dd);
    config.SlddFile = parent;
    local_write(configFile, jsonencode(config));
    fig = interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(varargin) true));
    figCleanup = onCleanup(@() delete(fig));
    html = findall(fig, 'Tag', 'InterfaceView');
    local_send(fig, 'Preview', '');
    assert(~isempty(html.UserData.Rows) && ~any([html.UserData.Rows.Selectable]));
    local_tick(fig, 1:size(local_rows(fig), 1), true);
    assert(local_ticked(fig) == 0, 'Read-only rows must not be ticked.');

    % A copy of the backend in the current folder must not run.
    local_write(fullfile(pwd, 'sync_bus_interfaces_from_excel.m'), 'error(''Shadow copy must not run.'');');
    shadowCleanup = onCleanup(@() delete(fullfile(sandbox, 'sync_bus_interfaces_from_excel.m')));
    rehash;
    local_send(fig, 'Preview', '');
    assert(contains(local_log(fig), 'Another copy of sync_bus_interfaces_from_excel'));
    clear shadowCleanup figCleanup;
    rehash;
    fprintf('PASS: unsafe workbook text, values, modes, types, confirmation, filters, shadowed backend.\n');
end

function local_testUsability(sandbox)
    folder = fullfile(sandbox, 'usability');
    mkdir(folder);
    dictionary = fullfile(folder, 'use.sldd');
    dd = Simulink.dictionary.archdata.create(dictionary);
    addElement(addDataInterface(dd, 'UseBus'), 'Keep');
    save(dd);
    close(dd);
    workbook = fullfile(folder, 'use.xlsx');
    header = {'Bus', 'Element', 'DataType', 'Status'};
    % Three leading blank rows, one inner blank row and a blank last Status.
    rows = [header; {'UseBus', 'New', 'single', 'Accept'; 'UseBus', 'Lower', 'single', 'accept'; '', '', '', ''; ...
        'UseBus', 'Padded', 'single', ' Accept '; 'UseBus', 'Keep', 'single', 'Accept'; ...
        'UseBus', 'New', 'single', ''; 'UseBus', 'Blank', 'single', ''}];
    writecell(rows, workbook, 'Sheet', 'One', 'Range', 'B4');
    summary = sync_bus_interfaces_from_excel(workbook, dictionary, 'all', 'preview');
    assert(isequal(summary.Changes.Interface, {'UseBus.New'; 'UseBus.Keep'}));
    assert(isequal(summary.Sources, {'One:5, One:10'; 'One:9'}));
    assert(isequal(summary.Skipped.Interface, {'UseBus.Blank'; 'UseBus.Lower'; 'UseBus.Padded'}));
    assert(isequal(summary.Skipped.Source, {'One:11'; 'One:6'; 'One:8'}));
    assert(contains(summary.Skipped.Reason{1}, 'blank') && contains(summary.Skipped.Reason{2}, '"accept"'));
    assert(contains(summary.Skipped.Reason{3}, '" Accept "'));
    % Without a Status column the row numbers must still match Excel.
    plain = fullfile(folder, 'plain.xlsx');
    writecell(rows([1 2], 1:3), plain, 'Sheet', 'One', 'Range', 'A4');
    summary = sync_bus_interfaces_from_excel(plain, dictionary, 'all', 'preview');
    assert(isempty(summary.Changes) && isequal(summary.Skipped.Source, {'One:5'}));

    config = struct('SourceXlsx', '', 'ProjectRoot', folder, 'ProjectFolderName', 'project', ...
        'ArchitectureFolder', 'arch', 'SlddFile', dictionary, 'ParametersFile', fullfile(folder, 'use.m'));
    configFile = fullfile(folder, 'config.json');
    local_write(configFile, jsonencode(config));
    fig = interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(varargin) true));
    figCleanup = onCleanup(@() delete(fig));
    html = findall(fig, 'Tag', 'InterfaceView');
    assert(~html.Data.CanPreview && ~html.Data.CanGenerate);
    local_send(fig, 'Load', struct('path', fullfile(folder, 'absent.xlsx')));
    assert(strcmp(html.Data.Level, 'error') && contains(html.Data.SourceError, 'absent.xlsx') && ~html.Data.CanGenerate);
    local_send(fig, 'Load', struct('path', workbook));
    assert(isempty(html.Data.SourceError) && html.Data.CanPreview && html.Data.CanGenerate);

    % Unchanged ticks return after a sheet change or Reload; changed rows do not.
    local_send(fig, 'Preview', '');
    assert(numel(html.UserData.Skipped) == 3);
    assert(contains(html.UserData.Log{end}, '2 difference(s), 2 can be applied. 3 not added.'));
    local_tick(fig, 1:2, true);
    local_send(fig, 'Sheets', struct('names', {{}}));
    assert(~html.Data.CanPreview && isempty(html.Data.Chosen));
    local_send(fig, 'Sheets', struct('names', {{'One'}}));
    local_send(fig, 'Preview', '');
    assert(local_ticked(fig) == 2, 'Unchanged ticks must return.');
    rows{6, 3} = 'uint8';
    writecell(rows, workbook, 'Sheet', 'One', 'Range', 'B4');
    writecell([header; {'UseBus', 'Keep', 'uint8', ''}], workbook, 'Sheet', 'Two');
    local_send(fig, 'Reload', '');
    assert(numel(html.Data.Sheets) == 2 && numel(html.Data.SelectedSheets) == 2);
    local_send(fig, 'Sheet', struct('name', 'Two', 'value', false));
    local_send(fig, 'Reload', '');
    assert(isequal(html.Data.SelectedSheets, {'One'}), 'Reload must keep cleared sheets cleared.');
    moved = [workbook '.away'];
    movefile(workbook, moved);
    local_send(fig, 'Reload', '');
    assert(~isempty(html.Data.SourceError) && isempty(html.Data.Sheets));
    movefile(moved, workbook);
    local_send(fig, 'Reload', '');
    assert(isequal(html.Data.SelectedSheets, {'One'}), 'A failed Reload must not tick sheets again.');
    assert(~contains(html.UserData.Log{end}, 'New:'));
    local_send(fig, 'Preview', '');
    shown = local_rows(fig);
    assert(shown{strcmp(shown(:, 3), 'UseBus.New'), 1} && ~shown{strcmp(shown(:, 3), 'UseBus.Keep'), 1});
    % A rejected Apply saves nothing and keeps ticks on unchanged rows.
    rows{6, 3} = 'int8';
    writecell(rows, workbook, 'Sheet', 'One', 'Range', 'B4');
    local_apply(fig);
    assert(strcmp(html.Data.Level, 'error') && isempty(local_rows(fig)));
    local_send(fig, 'Preview', '');
    shown = local_rows(fig);
    assert(shown{strcmp(shown(:, 3), 'UseBus.New'), 1} && local_ticked(fig) == 1);
    pause(1);
    sizes = [1180 920; 1180 668; 720 668];
    for k = 1:3
        fig.Position = [40 40 sizes(k, :)];
        drawnow;
        pause(1);
        exportapp(fig, fullfile(folder, sprintf('use-%d.png', k)));
    end

    % A refresh failure after saving must not look like a failed Apply.
    remover = timer('ExecutionMode', 'fixedSpacing', 'Period', 0.01, ...
        'TimerFcn', @(~, ~) local_removeAfterSave(fig, workbook));
    timerCleanup = onCleanup(@() delete(remover));
    start(remover);
    local_apply(fig);
    stop(remover);
    assert(~isfile(workbook), 'The fixture must break the refresh.');
    assert(strcmp(html.Data.Level, 'warn') && contains(html.UserData.Log{end}, 'Saved: 1 added'));
    assert(contains(html.UserData.Log{end}, 'could not be refreshed') && ~contains(html.UserData.Log{end}, 'ERROR'));
    dd = Simulink.dictionary.archdata.open(dictionary);
    assert(any(strcmp({getInterface(dd, 'UseBus').Elements.Name}, 'New')));
    close(dd);
    clear timerCleanup figCleanup;
    fprintf('PASS: skipped rows, Excel row numbers, kept ticks, reload, saved-but-not-refreshed.\n');
end

function local_testHeaderParity(sandbox, toolFolder)
    % Shared helpers are duplicated across the two backends on purpose (no
    % helper file); their code must stay identical.
    names = {'normalizeHeader', 'local_log'};
    files = {'generate_simulink_parameters.m', 'sync_bus_interfaces_from_excel.m'};
    for k = 1:numel(names)
        blocks = cell(1, numel(files));
        for f = 1:numel(files)
            blocks{f} = local_functionBlock(fileread(fullfile(toolFolder, files{f})), names{k});
        end
        assert(strcmp(blocks{1}, blocks{2}), '%s differs between the interface backends.', names{k});
    end

    % Header variants with '.', '/' and spaces must be found by both backends.
    folder = fullfile(sandbox, 'headers');
    mkdir(folder);
    workbook = fullfile(folder, 'variants.xlsx');
    header = {'Bus.', 'Element/', 'Data.Type', 'Dim/ension', 'Sta tus', 'Param.eter', 'Value'};
    writecell([header; {'VarBus', 'Sig1', 'single', '1', 'Accept', 'pVar1', 5}; ...
        {'VarBus', 'Sig3', '', '', 'remove', '', ''}; ...
        {'VarBus', 'Sig5', 'double', '2', 'Accept', '', ''}], workbook, 'Sheet', 'Variants');
    % 'Status Old' is a different header from 'Status' under both backends.
    staleBook = fullfile(folder, 'stale.xlsx');
    stale = {'Bus', 'Element', 'DataType', 'Status Old', 'Parameter', 'Value'};
    writecell([stale; {'VarBus', 'Sig4', '', 'remove', '', ''}], staleBook, 'Sheet', 'Stale');
    writecell({'Status', 'Parameter', 'Value', 'DataType', 'Element'; 'Accept', 'pGood', 1, 'double', 'e'}, ...
        staleBook, 'Sheet', 'Good');

    dictionary = fullfile(folder, 'variants.sldd');
    dd = Simulink.dictionary.archdata.create(dictionary);
    ddCleanup = onCleanup(@() local_close(dd));
    varBus = addDataInterface(dd, 'VarBus');
    addElement(varBus, 'Sig3');
    addElement(varBus, 'Sig4');
    sig5 = addElement(varBus, 'Sig5');
    sig5.Type.DataType = 'uint8';
    sig5.Dimensions = '1';
    save(dd);
    close(dd);
    [~, summary] = evalc('sync_bus_interfaces_from_excel(workbook, dictionary, ''Variants'', ''preview'')');
    assert(summary.ToAdd == 1 && summary.ToRemove == 1 && ~summary.Saved);
    % The Data.Type and Dim/ension columns must be read, not only Bus/Element/Status.
    sig5Rows = summary.Changes(strcmp(summary.Changes.Interface, 'VarBus.Sig5'), :);
    assert(any(strcmp(sig5Rows.Property, 'dataType')) && any(strcmp(sig5Rows.Property, 'dimensions')), ...
        'Data.Type and Dim/ension must be compared by sync.');
    [~, summary] = evalc('sync_bus_interfaces_from_excel(staleBook, dictionary, ''Stale'', ''preview'')');
    assert(summary.ToRemove == 0, 'Status Old must not act as Status in sync.');

    % The GUI sheet list uses its own probe: it must list a sheet with variant headers.
    config = struct('SourceXlsx', '', 'ProjectRoot', folder, 'ProjectFolderName', 'project', ...
        'ArchitectureFolder', 'arch', 'SlddFile', dictionary, 'ParametersFile', fullfile(folder, 'variants.m'));
    configFile = fullfile(folder, 'config.json');
    local_write(configFile, jsonencode(config));
    fig = interface_tools_gui(struct('ConfigFile', configFile, 'ConfirmFcn', @(varargin) true));
    figCleanup = onCleanup(@() delete(fig));
    html = findall(fig, 'Tag', 'InterfaceView');
    local_send(fig, 'Load', struct('path', workbook));
    assert(isempty(html.Data.SourceError) && isequal(html.Data.Sheets, {'Variants'}), ...
        'The GUI must list a sheet whose headers use punctuation variants.');
    clear figCleanup;
    % The probe must use the same rule as normalizeHeader (checked in the source).
    rule = '''[^a-zA-Z0-9]'', ''''';
    guiText = fileread(fullfile(toolFolder, 'interface_tools_gui.m'));
    assert(contains(guiText, ['regexprep(strtrim(string(v)), ' rule ')']) && ...
        contains(local_functionBlock(fileread(fullfile(toolFolder, files{2})), 'normalizeHeader'), ...
        ['regexprep(strtrim(in), ' rule ')']), 'The GUI sheet probe must use the normalizeHeader rule.');

    % A wider alias match must not outrank the first alias: DataType wins over DataType(Element).
    pickBook = fullfile(folder, 'pick.xlsx');
    writecell({'Bus', 'Element', 'DataType(Element)', 'DataType', 'Status'; ...
        'VarBus', 'Sig4', 'uint8', 'double', 'Accept'}, pickBook, 'Sheet', 'Pick');
    dd = Simulink.dictionary.archdata.open(dictionary);
    pickElement = getElement(getInterface(dd, 'VarBus'), 'Sig4');
    pickElement.Type.DataType = 'double';
    save(dd);
    close(dd);
    [~, summary] = evalc('sync_bus_interfaces_from_excel(pickBook, dictionary, ''Pick'', ''preview'')');
    assert(isempty(summary.Changes), 'DataType must outrank DataType(Element) whatever the column order.');

    output = fullfile(folder, 'variants.m');
    [~, result] = evalc('generate_simulink_parameters(workbook, output, ''Variants'')');
    assert(result.Exported == 1 && result.Warnings == 0);
    assert(contains(fileread(output), 'pVar1 = Simulink.Parameter;'));
    warnState = warning('off', 'all');
    warnCleanup = onCleanup(@() warning(warnState));
    [~, result] = evalc('generate_simulink_parameters(staleBook, output, ["Good", "Stale"])');
    assert(result.Exported == 1 && result.Warnings == 1, 'Status Old must not act as Status in generate.');
    assert(contains(fileread(output), 'pGood = Simulink.Parameter;'));
end

function block = local_functionBlock(text, name)
    % Code of one top-level function, without comment lines, CR and trailing blanks.
    text = strrep(text, sprintf('\r'), '');
    pattern = ['(?m)^function [^\n]*\<' name '\>\(.*?^end[ \t]*$'];
    block = regexp(text, pattern, 'match', 'once');
    assert(~isempty(block), 'Function %s not found.', name);
    lines = regexp(block, '\n', 'split');
    lines = regexprep(lines, '\s+$', '');
    lines = lines(~cellfun(@(l) startsWith(strtrim(l), '%'), lines));
    block = strjoin(lines, newline);
end

function local_removeAfterSave(fig, workbook)
    if contains(local_log(fig), 'Applied: ') && isfile(workbook), delete(workbook); end
end

function accepted = local_answer(dialog, message)
    dialog('message') = message; %#ok<NASGU> containers.Map is a handle.
    accepted = dialog('accept');
end

function local_send(fig, name, data)
% Send the same event as the HTML page.
    html = findall(fig, 'Tag', 'InterfaceView');
    html.HTMLEventReceivedFcn(html, struct('HTMLEventName', name, 'HTMLEventData', {data}));
end

function local_tick(fig, rows, value)
    html = findall(fig, 'Tag', 'InterfaceView');
    local_send(fig, 'Tick', struct('revision', html.UserData.Revision, 'rows', rows, 'value', value));
end

function local_apply(fig)
    html = findall(fig, 'Tag', 'InterfaceView');
    local_send(fig, 'Apply', struct('revision', html.UserData.Revision, 'hidden', 0));
end

function rows = local_rows(fig)
% Ticks and cells exactly as sent to the page.
    html = findall(fig, 'Tag', 'InterfaceView');
    items = html.UserData.Rows;
    rows = cell(0, 6);
    if ~isempty(items)
        cells = struct2cell(items).';
        rows = [html.Data.Chosen(:), cells(:, 1:5)];
    end
end

function count = local_ticked(fig)
    html = findall(fig, 'Tag', 'InterfaceView');
    count = sum(cell2mat(html.Data.Chosen));
end

function text = local_log(fig)
    html = findall(fig, 'Tag', 'InterfaceView');
    text = strjoin(html.UserData.Log, newline);
end

function local_failParameterRead(message)
    if contains(message, '[READ PARAMETERS]')
        error('InterfaceTools:TestFailure', 'Simulated parameter read failure.');
    end
end

function local_attemptBusyClose(clock, fig)
    % A timer may fire before callback entry; close only after work has begun.
    if isvalid(fig) && findall(fig, 'Tag', 'InterfaceView').Data.Busy
        setappdata(fig, 'ReviewCloseAttempted', true);
        before = findall(fig, 'Tag', 'InterfaceView').Data;
        local_send(fig, 'Sheets', struct('names', {{}}));
        local_send(fig, 'Load', struct('path', ''));
        after = findall(fig, 'Tag', 'InterfaceView').Data;
        assert(isequal(before.SelectedSheets, after.SelectedSheets) && strcmp(before.Source, after.Source), ...
            'Requests sent while busy must be ignored.');
        setappdata(fig, 'BusyRequestsIgnored', true);
        close(fig);
        stop(clock);
    end
end

function local_failAfterProperty(message, element)
    if nargin < 2, element = 'Properties.APlain'; end
    if contains(message, ['[~] ' element])
        error('InterfaceTools:TestFailure', 'Simulated failure after property mutation.');
    end
end

function local_expectError(action, identifier)
    rejected = false;
    try
        action();
    catch ME
        rejected = strcmp(ME.identifier, identifier);
    end
    assert(rejected, 'Expected error: %s', identifier);
end

function local_write(file, contents)
    fid = fopen(file, 'w');
    cleanup = onCleanup(@() fclose(fid));
    fprintf(fid, '%s\n', contents);
end

function bytes = local_bytes(file)
    fid = fopen(file, 'rb');
    cleanup = onCleanup(@() fclose(fid));
    bytes = fread(fid, inf, '*uint8');
end

function local_close(dd)
    try
        close(dd);
    catch
    end
end

function local_restore(previousPath, previousFolder, sandbox)
    openFiles = Simulink.data.dictionary.getOpenDictionaryPaths();
    for k = 1:numel(openFiles)
        if startsWith(openFiles{k}, [sandbox filesep], 'IgnoreCase', ispc)
            dictionary = Simulink.data.dictionary.open(openFiles{k});
            discardChanges(dictionary);
            close(dictionary);
        end
    end
    cd(previousFolder);
    path(previousPath);
    clear sldd2excel_main;
end
