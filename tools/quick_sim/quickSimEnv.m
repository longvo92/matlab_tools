function [model, report] = quickSimEnv(varargin)
%QUICKSIMENV Spin up a fresh model, load data files, link a data dictionary, and grab a config set.
% Version: 1.0.2 (Quick simulation setup).
%
%   Fast pre-run setup in one call:
%     1. Creates a new empty model and opens it (like Ctrl+N).
%     2. Loads every data file you name: .mat files go straight into the new
%        model's workspace, .m files are run as scripts in the base workspace.
%     3. Links a Simulink data dictionary (.sldd) to the model if you name one.
%     4. Scans the base workspace for a Simulink.ConfigSet and links it to the
%        new model as the active configuration (a config reference, so the model
%        stays in sync with the workspace variable).
%
%   MODEL = QUICKSIMENV
%   MODEL = QUICKSIMENV(ITEM1, ITEM2, ...)
%   MODEL = QUICKSIMENV({ITEM1, ITEM2, ...})
%   [MODEL, REPORT] = QUICKSIMENV(...)
%
%       ITEMn    each argument is one of:
%                  * a .mat file, copied into the new model's workspace;
%                  * a .m script, run in the base workspace;
%                  * a .sldd file, linked to the model as its data dictionary;
%                  * the literal word 'sldd', which links the first .sldd found in
%                    the open Simulink project (or, with no project, the current
%                    folder tree).
%                A data-file name without extension is resolved as .mat then .m.
%                Data files load in the order given. Pass no argument at all to
%                only create the model and link the config.
%       MODEL    name of the new model.
%       REPORT   struct describing what happened:
%                  .model    model name
%                  .loaded   struct array (name, type, modelVars, baseVars) of files
%                            that loaded; modelVars lists the variables copied into
%                            the model workspace. baseVars lists the variables a
%                            .mat file put in the base workspace, or, for a .m
%                            script, the new base-workspace variables the script
%                            created; variables it overwrote are not listed
%                  .skipped  struct array (name, reason) of files that did not
%                  .sldd     resolved path of the dictionary linked, '' if none
%                  .config   base workspace config variable linked, '' if none
%
%   Where .mat variables go:
%     Variables from a .mat file are copied into the model workspace. They stay
%     out of the base workspace, only this model sees them, and saving the model
%     saves them inside the model file. A model workspace cannot store some kinds
%     of object, so these go to the base workspace instead:
%       * Simulink.Bus, Simulink.ConnectionBus, Simulink.AliasType,
%         Simulink.ValueType, Simulink.Variant (Simulink.VariantExpression)
%       * Simulink.NumericType with IsAlias set to true
%       * Simulink.Signal and its subclasses (AUTOSAR.Signal, ...) whose storage
%         class is not Auto
%       * Simulink.ConfigSet and Simulink.ConfigSetRef, so that step 4 finds them
%     A .m script runs in the base workspace, so it cannot read variables that an
%     earlier .mat file put in the model workspace.
%
%   Nothing is mandatory and nothing is fatal: a data file or dictionary that is
%   missing, has an unsupported extension, or errors is reported as skipped with a
%   warning, the rest still load, and the model and config work is still done. A
%   model links a single dictionary; if several are named the first wins.
%   Linking an external dictionary adds its folder to this session's MATLAB
%   path so the model can resolve the dictionary by name. Failed links restore
%   the previous path and leave the model unlinked.
%
%   The config set is found automatically: the first base workspace variable of
%   class Simulink.ConfigSet (or Simulink.ConfigSetRef) is used. If none exists,
%   the model keeps its default configuration and a note is printed.
%
%   Examples:
%       quickSimEnv('drive_cycle.mat')
%       quickSimEnv('drive_cycle.mat', 'calib_params.m', 'bus_defs.mat')
%       quickSimEnv('drive_cycle.mat', 'projData.sldd')
%       quickSimEnv('drive_cycle.mat', 'sldd')   % auto-find the project dictionary
%       quickSimEnv({'drive_cycle.mat', 'calib_params.m'})
%       quickSimEnv                              % new model + config, no data
%
%   Copy this file anywhere on the MATLAB path and call it; it has no
%   dependencies on other files in this repository.

    items = local_fileList(varargin);
    [dataFiles, slddReqs] = local_classify(items);

    model = local_newModel();
    try
        open_system(model);
    catch err
        % A display problem must not sink the rest of the setup; the model is
        % already created and every later step works on it unopened.
        warning('quickSimEnv:open', 'Could not open %s: %s', model, err.message);
    end

    report = struct('model', model, ...
                    'loaded',  struct('name', {}, 'type', {}, 'modelVars', {}, 'baseVars', {}), ...
                    'skipped', struct('name', {}, 'reason', {}), ...
                    'sldd', '', ...
                    'config', '');

    for i = 1:numel(dataFiles)
        [ok, kind, modelVars, baseVars, reason] = local_loadOne(dataFiles{i}, model);
        if ok
            entry = struct('name', dataFiles{i}, 'type', kind, ...
                           'modelVars', {modelVars}, 'baseVars', {baseVars});
            report.loaded(end+1) = entry;
            local_printLoaded(entry, model);
        else
            report.skipped(end+1) = struct('name', dataFiles{i}, 'reason', reason);
            warning('quickSimEnv:skipped', 'Skipped %s: %s', dataFiles{i}, reason);
        end
    end

    report.sldd = local_linkSldd(model, slddReqs);
    report.config = local_attachWorkspaceConfig(model);

    if nargout == 0
        fprintf('%s: %d file(s) loaded, %d skipped, dictionary %s, config %s.\n', ...
                model, numel(report.loaded), numel(report.skipped), ...
                local_nameText(report.sldd, 'none'), local_nameText(report.config, 'default'));
        clear model report;
    end
end

% -------------------------------------------------------------------------
function [dataFiles, slddReqs] = local_classify(items)
    % Split the flat item list into data files and data-dictionary requests.
    dataFiles = {};
    slddReqs = {};
    for i = 1:numel(items)
        [~, base, ext] = fileparts(items{i});
        if strcmpi(ext, '.sldd') || (isempty(ext) && strcmpi(base, 'sldd'))
            slddReqs{end+1} = items{i}; %#ok<AGROW>
        else
            dataFiles{end+1} = items{i}; %#ok<AGROW>
        end
    end
end

% -------------------------------------------------------------------------
function files = local_fileList(args)
    % Flatten the argument list: char names, string arrays and nested cells.
    files = {};
    for i = 1:numel(args)
        a = args{i};
        if isempty(a)
            continue;   % '' or {} means "no data file", not an error
        elseif ischar(a)
            files{end+1} = a; %#ok<AGROW>
        elseif isa(a, 'string')
            files = [files, cellstr(reshape(a, 1, []))]; %#ok<AGROW>
        elseif iscell(a)
            files = [files, local_fileList(a)]; %#ok<AGROW>
        else
            warning('quickSimEnv:badArg', ...
                    'Ignoring an argument of class %s; expected char, string, or cell.', ...
                    class(a));
        end
    end
end

% -------------------------------------------------------------------------
function name = local_newModel()
    % Mimic Ctrl+N: create a uniquely named empty model without asking for a name.
    base = 'untitled';
    name = base;
    k = 0;
    while exist(name, 'file') == 4 || bdIsLoaded(name)
        k = k + 1;
        name = sprintf('%s%d', base, k);
    end
    new_system(name, 'Model');
end

% -------------------------------------------------------------------------
function [ok, kind, modelVars, baseVars, reason] = local_loadOne(fileName, model)
    ok = false;
    kind = '';
    modelVars = {};
    baseVars = {};
    reason = '';

    [~, ~, ext] = fileparts(fileName);
    if ~isempty(ext) && ~any(strcmpi(ext, {'.mat', '.m'}))
        reason = sprintf('unsupported file type ''%s'' (.mat and .m only)', ext);
        return;
    end

    [fullPath, kind] = local_resolve(fileName);
    if isempty(fullPath)
        reason = 'file not found';
        return;
    end

    try
        if strcmp(kind, 'mat')
            [modelVars, baseVars] = local_loadMat(fullPath, model);
        else
            % Run in the base workspace so the script's variables land there.
            before = evalin('base', 'who');
            evalin('base', sprintf('run(''%s'');', local_quote(fullPath)));
            baseVars = setdiff(evalin('base', 'who'), before);
        end
    catch err
        kind = '';
        modelVars = {};
        baseVars = {};
        reason = err.message;
        return;
    end
    modelVars = reshape(modelVars, 1, []);
    baseVars = reshape(baseVars, 1, []);
    ok = true;
end

% -------------------------------------------------------------------------
function [modelVars, baseVars] = local_loadMat(fullPath, model)
    % Copy a .mat file's variables into the model workspace, except the objects
    % a model workspace cannot store; those go to the base workspace.
    data = load(fullPath, '-mat');
    names = fieldnames(data);
    values = struct2cell(data);
    toBase = cellfun(@local_needsBaseWorkspace, values);

    mws = get_param(model, 'ModelWorkspace');
    for k = 1:numel(names)
        if toBase(k)
            assignin('base', names{k}, values{k});
        else
            assignin(mws, names{k}, values{k});
        end
    end
    modelVars = names(~toBase);
    baseVars = names(toBase);
end

% -------------------------------------------------------------------------
function tf = local_needsBaseWorkspace(value)
    % Simulink only resolves these from the base workspace or a data dictionary.
    % Config sets are on the list because a config reference cannot point into a
    % model workspace, and the config-link step searches the base workspace.
    if isa(value, 'Simulink.NumericType')
        tf = value.IsAlias;
    elseif isa(value, 'Simulink.Signal')
        tf = ~strcmp(value.CoderInfo.StorageClass, 'Auto');
    else
        baseOnly = {'Simulink.Bus', 'Simulink.ConnectionBus', 'Simulink.AliasType', ...
                    'Simulink.ValueType', 'Simulink.Variant', 'Simulink.VariantExpression', ...
                    'Simulink.ConfigSet', 'Simulink.ConfigSetRef'};
        tf = any(cellfun(@(c) isa(value, c), baseOnly));
    end
end

% -------------------------------------------------------------------------
function local_printLoaded(entry, model)
    if ~strcmp(entry.type, 'mat')
        fprintf('Ran %s in base workspace: %d new variable(s) (overwritten ones are not listed).\n', ...
                entry.name, numel(entry.baseVars));
        return;
    end
    if ~isempty(entry.modelVars) || isempty(entry.baseVars)
        fprintf('Loaded %d variable(s) from %s into %s model workspace.\n', ...
                numel(entry.modelVars), entry.name, model);
    end
    if ~isempty(entry.baseVars)
        fprintf('Loaded %d variable(s) from %s into base workspace (a model workspace cannot store them).\n', ...
                numel(entry.baseVars), entry.name);
    end
end

% -------------------------------------------------------------------------
function [fullPath, kind] = local_resolve(fileName)
    % Locate the file (as given, or by trying .mat then .m) and classify it.
    fullPath = '';
    kind = '';

    [~, ~, ext] = fileparts(fileName);
    if isempty(ext)
        candidates = {[fileName '.mat'], [fileName '.m']};
    else
        candidates = {fileName};
    end

    for i = 1:numel(candidates)
        p = local_fullPath(candidates{i});
        if ~isempty(p)
            [~, ~, e] = fileparts(candidates{i});
            fullPath = p;
            kind = lower(e(2:end));
            return;
        end
    end
end

% -------------------------------------------------------------------------
function p = local_fullPath(f)
    p = '';
    if exist(f, 'file') ~= 2
        return;
    end
    p = which(f);
    if ~isempty(p) && exist(p, 'file') == 2
        return;
    end
    % On disk but not resolvable through the MATLAB path (relative folder, say).
    [d, n, e] = fileparts(f);
    if isempty(d)
        d = pwd;
    end
    p = fullfile(d, [n e]);
end

% -------------------------------------------------------------------------
function s = local_quote(s)
    % Escape single quotes so the path survives being embedded in an eval string.
    s = strrep(s, '''', '''''');
end

% -------------------------------------------------------------------------
function linked = local_linkSldd(model, reqs)
    % Link one .sldd data dictionary to the model. A model holds a single
    % dictionary, so if several are requested the first that resolves wins.
    linked = '';
    if isempty(reqs)
        return;
    end

    dictPath = '';
    for i = 1:numel(reqs)
        p = local_resolveSldd(reqs{i});
        if isempty(p)
            warning('quickSimEnv:noSldd', 'Data dictionary not found for ''%s''.', reqs{i});
        elseif isempty(dictPath)
            dictPath = p;
        else
            warning('quickSimEnv:manySldd', ...
                    'A model links one data dictionary; ignoring extra ''%s''.', reqs{i});
        end
    end
    if isempty(dictPath)
        return;
    end

    [dictionaryFolder, name, extension] = fileparts(dictPath);
    dictionaryName = [name extension];
    previousPath = path;
    try
        % R2024a DataDictionary accepts a name, not an absolute file path.
        addpath(dictionaryFolder);
        dictionary = Simulink.data.dictionary.open(dictPath);
        dictPath = dictionary.filepath;
        set_param(model, 'DataDictionary', dictionaryName);
        resolved = Simulink.data.dictionary.open(get_param(model, 'DataDictionary'));
        if ~strcmp(resolved.filepath, dictionary.filepath)
            error('quickSimEnv:dictionaryMismatch', 'The model resolved a different data dictionary.');
        end
        linked = dictPath;
        fprintf('Linked data dictionary ''%s'' to %s.\n', dictPath, model);
    catch err
        set_param(model, 'DataDictionary', '');
        path(previousPath);
        warning('quickSimEnv:slddLink', 'Could not link ''%s'': %s', dictPath, err.message);
    end
end

% -------------------------------------------------------------------------
function p = local_resolveSldd(req)
    % Resolve a dictionary request to a .sldd path: the literal 'sldd' auto-finds
    % the project dictionary, anything else is treated as a .sldd file name.
    [~, base, ext] = fileparts(req);
    if isempty(ext) && strcmpi(base, 'sldd')
        p = local_findFirstSldd();
        return;
    end
    if isempty(ext)
        req = [req '.sldd'];
    end
    p = local_fullPath(req);
end

% -------------------------------------------------------------------------
function p = local_findFirstSldd()
    % First .sldd in the open Simulink project, else in the current folder tree.
    p = '';
    try
        proj = matlab.project.rootProject;   % [] when no project is open
        if ~isempty(proj)
            files = proj.Files;
            for i = 1:numel(files)
                [~, ~, e] = fileparts(files(i).Path);
                if strcmpi(e, '.sldd')
                    p = files(i).Path;
                    return;
                end
            end
        end
    catch
        % Project API unavailable or unhappy; fall through to a folder search.
    end
    d = dir(fullfile(pwd, '**', '*.sldd'));
    if ~isempty(d)
        p = fullfile(d(1).folder, d(1).name);
    end
end

% -------------------------------------------------------------------------
function linked = local_attachWorkspaceConfig(model)
    linked = '';
    varName = local_findConfigVar();
    if isempty(varName)
        fprintf('No Simulink.ConfigSet found in base workspace; using default config.\n');
        return;
    end

    refName = 'CfgRef';
    try
        csr = Simulink.ConfigSetRef;
        csr.Name = refName;
        csr.SourceName = varName;   % live link to the base workspace variable

        if ~isempty(getConfigSet(model, refName))
            detachConfigSet(model, refName);
        end
        attachConfigSet(model, csr, true);
        setActiveConfigSet(model, refName);
        linked = varName;
        fprintf('Linked config ''%s'' from base workspace to %s.\n', varName, model);
    catch err
        % Leave the model on its default config rather than aborting the setup.
        warning('quickSimEnv:configLink', ...
                'Could not link config ''%s'': %s', varName, err.message);
    end
end

% -------------------------------------------------------------------------
function varName = local_findConfigVar()
    % First base workspace variable holding a config set (or config reference).
    varName = '';
    vars = evalin('base', 'whos');
    for i = 1:numel(vars)
        if any(strcmp(vars(i).class, {'Simulink.ConfigSet', 'Simulink.ConfigSetRef'}))
            varName = vars(i).name;
            return;
        end
    end
end

% -------------------------------------------------------------------------
function txt = local_nameText(name, emptyWord)
    if isempty(name)
        txt = emptyWord;
    else
        txt = sprintf('''%s''', name);
    end
end
