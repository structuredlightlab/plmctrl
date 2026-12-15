function plm = PLMController(varargin)
% PLMController: Initializes and manages a controller for PLM hardware.
%
% MATLAB counterpart of PLMController.py. Two call styles are supported:
%
% Model-based:
%   plm = PLMController(model)
%   plm = PLMController(model, dll_path, x0, y0, 'Name', Value, ...)
%     model       : '.67NIRalpha', '.67NIRgamma' or '.67VIS'
%     dll_path    : path to plmctrl.dll (default: 'plmctrl', found on the MATLAB path)
%     x0, y0      : position of the PLM window (default: 1920, 0). The top-left corner
%                   of your main monitor is (0, 0); x0 and y0 are relative to that.
%   Name-value options:
%     'MAX_FRAMES'  : max RGB frames held in memory (default: 120)
%     'nir_variant' : 'alpha' or 'gamma' (overrides the model's variant)
%     'header_path' : path to plmctrl.h (default: 'plmctrl.h', found on the MATLAB path)
%
% Explicit dimensions (legacy):
%   plm = PLMController(MAX_FRAMES, width, height, x0, y0, 'Name', Value, ...)
%     0.67" VIS PLM is 1358 x 800, 0.67" NIR PLM is 904 x 800 (width, height).
%
% Memory layout: MATLAB arrays are column-major, so the Python (num, M, N) phase stack
% is (N, M, num) here, and the Python (H, W) frame is (W, H) here.
%
% Outputs:
%   - plm: A structure containing PLM control methods and properties.

NIR_ALPHA = 0;
NIR_GAMMA = 1;

if nargin < 1
    error('PLMController: pass a model name or (MAX_FRAMES, width, height, ...)');
end

dll_path = 'plmctrl';
header_path = 'plmctrl.h';
x0 = 1920;
y0 = 0;
MAX_FRAMES = 120;
requested_nir_variant = [];

if ischar(varargin{1}) || isstring(varargin{1})
    model = char(varargin{1});
    switch model
        case '.67NIRalpha', N = 904;  M = 800; requested_nir_variant = NIR_ALPHA;
        case '.67NIRgamma', N = 904;  M = 800; requested_nir_variant = NIR_GAMMA;
        case '.67VIS',      N = 1358; M = 800;
        otherwise
            error('Unknown PLM model ''%s''. Known: .67NIRalpha, .67NIRgamma, .67VIS', model);
    end
    [pos, opts] = split_args(varargin(2:end));
    if numel(pos) > 0, dll_path = pos{1}; end
    if numel(pos) > 1, x0 = pos{2}; end
    if numel(pos) > 2, y0 = pos{3}; end
else
    % Legacy: (MAX_FRAMES, width, height, x0, y0)
    [pos, opts] = split_args(varargin);
    if numel(pos) < 3
        error('PLMController: expected (MAX_FRAMES, width, height, x0, y0)');
    end
    MAX_FRAMES = pos{1};
    N = pos{2};
    M = pos{3};
    if numel(pos) > 3, x0 = pos{4}; end
    if numel(pos) > 4, y0 = pos{5}; end
end

for k = 1:2:numel(opts)
    switch lower(opts{k})
        case 'max_frames',  MAX_FRAMES = opts{k+1};
        case 'nir_variant', requested_nir_variant = opts{k+1};
        case 'dll_path',    dll_path = opts{k+1};
        case 'header_path', header_path = opts{k+1};
        case 'x0',          x0 = opts{k+1};
        case 'y0',          y0 = opts{k+1};
        otherwise
            error('PLMController: unknown option ''%s''', opts{k});
    end
end

plm.MAX_FRAMES = MAX_FRAMES;
plm.N = N;
plm.M = M;
plm.x0 = x0;
plm.y0 = y0;

% Load the 'plmctrl' library if it is not already loaded
if ~libisloaded('plmctrl')
    [~, ~] = loadlibrary(dll_path, header_path, 'alias', 'plmctrl');
end

% Assign functions to the `plm` structure for controlling the PLM
plm.Open = @Open;                         % Opens the USB communication with the PLM
plm.StartUI = @StartUI;                   % Setup the PLM window and UI
plm.InsertFrames = @InsertFrames;         % Insert hologram frames into the PLM
plm.SetFrameSequence = @SetFrameSequence; % Set the sequence of frames for display
plm.StartSequence = @StartSequence;       % Start displaying the sequence of frames
plm.Play = @Play;                         % PLM starts reading from the screen
plm.Stop = @Stop;                         % PLM stops reading from the screen
plm.StopUI = @StopUI;                     % Stop the PLM UI
plm.PauseUI = @PauseUI;                   % Pause the PLM UI
plm.ResumeUI = @ResumeUI;                 % Resume the PLM UI
plm.SetFrame = @SetFrame;                 % Set a specific frame to display
plm.SetPhaseMap = @SetPhaseMap;           % Set the VIS phase map (16 levels x 4 cells)
plm.SetPhaseMapNIR = @SetPhaseMapNIR;     % Set the NIR phase map (32 levels x 6 cells)
plm.SetWindowed = @SetWindowed;           % Windowed mode -- good for testing
plm.SetWindowedMode = @SetWindowed;       % Old name, kept for existing scripts
plm.ShowDebugPanel = @ShowDebugPanel;     % Show or hide the debug panel in the UI

% NIR variant and phase LUTs
plm.SetNIRVariant = @SetNIRVariant;       % 'alpha' (odd/even column LUTs) or 'gamma' (one shared LUT)
plm.GetNIRVariant = @GetNIRVariant;       % Returns 'alpha', 'gamma', or '' for VIS
plm.LUTShape = @LUTShape;                 % [1 17] VIS, [1 32] NIR gamma, [2 32] NIR alpha (odd; even)
plm.SetLUT = @SetLUT;                     % Set the phase LUT of the active mode, in [0, 1]
plm.GetLUT = @GetLUT;                     % Get the phase LUT of the active mode
plm.ResetLUTs = @ResetLUTs;               % Restore all phase LUTs to the built-in defaults

% Bitpacking -- all dispatch VIS/NIR by plm.is_nir
plm.FrameShape = @FrameShape;             % uint8 RGBA frame size for the PLM's own (N, M)
plm.FrameShapeFor = @FrameShapeFor;       % uint8 RGBA frame size for holograms of size (N, M)
plm.BitpackHolograms = @BitpackHolograms;             % CPU
plm.BitpackHologramsGPU = @BitpackHologramsGPU;       % GPU
plm.BitpackHologramsGPUPtr = @BitpackHologramsGPUPtr; % GPU, user-provided libpointers
plm.BitpackAndInsertGPU = @BitpackAndInsertGPU;       % GPU, straight into the PLM frame buffer
plm.Cleanup = @cleanup;                   % Stop the UI and unload the library

% PLM configuring functions
plm.SetSource = @SetSource;
plm.SetPortSwap = @SetPortSwap;
plm.SetConnectionType = @SetConnectionType;
plm.GetConnectionType = @GetConnectionType;
plm.SetVideoPatternMode = @SetVideoPatternMode;
plm.GetVideoPatternMode = @GetVideoPatternMode;
plm.UpdateLUT = @UpdateLUT;
plm.SetPixelMode = @SetPixelMode;
plm.Configure = @Configure;

% Lock in N/M on the DLL side so it can infer PLM type (VIS vs NIR),
% then read it back. is_nir drives bitpack dispatch and frame shape.
calllib('plmctrl', 'SetPLMWindowPos', plm.N, plm.M, plm.x0, plm.y0);
plm.is_nir = logical(calllib('plmctrl', 'GetPLMType'));
plm.frame_shape = FrameShapeFor(plm.N, plm.M);
nir_variant = [];
if plm.is_nir
    if isempty(requested_nir_variant)
        requested_nir_variant = NIR_ALPHA;
    end
    SetNIRVariant(requested_nir_variant);
elseif ~isempty(requested_nir_variant)
    error('NIR variant can only be set for NIR PLM models');
end
% Snapshot only: the struct is a copy, so use plm.GetNIRVariant() after plm.SetNIRVariant().
plm.nir_variant = GetNIRVariant();

    function out = GetVideoPatternMode()
        out = calllib('plmctrl', 'GetVideoPatternMode');
    end

    function out = GetConnectionType()
        out = calllib('plmctrl', 'GetConnectionType');
    end

    function out = Open()
        out = calllib('plmctrl', 'Open');
        if out == -1
            error('Failed to open PLM connection (Is LightCrafter open?)');
        end
    end

    function out = Play()
        out = calllib('plmctrl', 'Play');
        if out == -1
            error('Failed to start the sequence display');
        end
    end

    function out = Stop()
        out = calllib('plmctrl', 'Stop');
        if out == -1
            error('Failed to stop the sequence display');
        end
    end

% Function to setup the PLM window on the specified coordinates
    function StartUI()
        calllib('plmctrl', 'SetPLMWindowPos', plm.N, plm.M, plm.x0, plm.y0);
        calllib('plmctrl', 'StartUI', plm.MAX_FRAMES);
    end

    function SetWindowed(windowed_mode)
        validateattributes(windowed_mode, {'logical', 'numeric'}, {'scalar'});
        calllib('plmctrl', 'SetWindowed', logical(windowed_mode));
    end

    function ShowDebugPanel(show)
        validateattributes(show, {'logical', 'numeric'}, {'scalar'});
        calllib('plmctrl', 'ShowDebugPanel', logical(show));
    end

% ---- NIR variant / LUTs ----

    function SetNIRVariant(variant)
        % 'alpha' uses odd/even column LUTs; 'gamma' uses one shared LUT.
        if ~plm.is_nir
            error('NIR variant can only be set for NIR PLM models');
        end
        variant_id = normalize_nir_variant(variant);
        if ~calllib('plmctrl', 'SetNIRVariant', int32(variant_id))
            error('NIR variant must be ''alpha'', ''gamma'', 0, or 1');
        end
        nir_variant = variant_id;
    end

    function name = GetNIRVariant()
        if isempty(nir_variant)
            name = '';
        elseif nir_variant == NIR_GAMMA
            name = 'gamma';
        else
            name = 'alpha';
        end
    end

    function id = normalize_nir_variant(variant)
        msg = 'NIR variant must be ''alpha'', ''gamma'', 0, or 1';
        if ischar(variant) || isstring(variant)
            key = lower(regexprep(char(variant), '[\s_-]', ''));
            switch key
                case 'alpha', id = NIR_ALPHA;
                case 'gamma', id = NIR_GAMMA;
                otherwise, error(msg);
            end
        elseif isnumeric(variant) && isscalar(variant) && any(variant == [NIR_ALPHA, NIR_GAMMA])
            id = double(variant);
        else
            error(msg);
        end
    end

    function shape = LUTShape()
        if ~plm.is_nir
            shape = [1 17];
        elseif nir_variant == NIR_GAMMA
            shape = [1 32];
        else
            shape = [2 32];
        end
    end

    function SetLUT(lut)
        % Phase LUT of the active mode, normalised to [0, 1]. See plm.LUTShape().
        % NIR alpha takes a 2x32 matrix (row 1 = odd columns, row 2 = even) or 64 values.
        shape = LUTShape();
        if ismatrix(lut) && isequal(size(lut), shape)
            lut = reshape(lut.', 1, []);   % row-major, like the DLL expects
        end
        lut = single(lut(:)).';
        n = prod(shape);
        if numel(lut) ~= n
            error('lut must have shape [%s] (%d values), got %d', num2str(shape), n, numel(lut));
        end
        if any(~isfinite(lut)) || min(lut) < 0 || max(lut) > 1
            error('lut values must be finite and within [0, 1]');
        end
        if ~calllib('plmctrl', 'SetLookupTable', lut, int32(n))
            error('SetLookupTable failed');
        end
    end

    function lut = GetLUT()
        shape = LUTShape();
        n = prod(shape);
        [ok, lut] = calllib('plmctrl', 'GetLookupTable', zeros(1, n, 'single'), int32(n));
        if ~ok
            error('GetLookupTable failed');
        end
        lut = reshape(lut, fliplr(shape)).';   % row-major -> shape
    end

    function ResetLUTs()
        calllib('plmctrl', 'ResetLookupTables');
    end

% ---- Frames / sequences ----

    function shape = FrameShape()
        % uint8 RGBA frame size [W, H] for the PLM's own (N, M).
        % NIR: [4*(3N+4), 2M]; VIS: [4*2N, 2M].
        shape = FrameShapeFor(plm.N, plm.M);
    end

    function shape = FrameShapeFor(N, M)
        % Bitpacking is not restricted to the PLM's own dimensions, so an output
        % buffer must be sized from the phase array's (N, M), not from plm.N/plm.M.
        % Only panel-sized frames can be inserted into the display sequence.
        if plm.is_nir
            active_w = 3*N + 4;
        else
            active_w = 2*N;
        end
        shape = [4*active_w, 2*M];
    end

    function [N, M, num_patterns] = phase_dims(phase, same_phase)
        % (N, M, num_patterns) read off a phase array: (N, M) if same_phase
        % else (N, M, num_patterns). The DLL reads exactly N*M*num_patterns
        % floats -- passing plm.N/plm.M for a differently shaped array reads
        % out of bounds.
        if same_phase
            if ~ismatrix(phase)
                error('with same_phase = true, phase must be a 2D (N, M) array');
            end
            num_patterns = 24;
        else
            if ndims(phase) > 3
                error('phase must be a 3D (N, M, num_patterns) array of single');
            end
            num_patterns = size(phase, 3);
        end
        N = size(phase, 1);
        M = size(phase, 2);
        if num_patterns > 24
            error('at most 24 holograms per frame, got %d', num_patterns);
        end
        % The DLL's phase buffer and hologram texture are allocated once, at
        % StartUI, from the PLM dimensions -- smaller is fine, larger overruns them.
        if N > plm.N || M > plm.M
            error(['phase is (N, M) = (%d, %d); the DLL''s GPU buffers are allocated ' ...
                   'for (%d, %d) at StartUI and cannot take more'], N, M, plm.N, plm.M);
        end
    end

    function res = InsertFrames(frames, offset, format)
        % frames: uint8, a single (W, H) frame or a (W, H, F) stack
        % offset: index in the PLM sequence to start inserting at
        % format: 0 for RGB, 1 for RGBA
        validateattributes(frames, {'uint8'}, {'3d'});
        validateattributes(offset, {'numeric'}, {'scalar', 'nonnegative', 'integer'});
        validateattributes(format, {'numeric'}, {'scalar', 'integer'});

        % InsertPLMFrame takes no size: it reads num_frames * channels *
        % active_w * 2M bytes, from the DLL's own (N, M). Anything else is read
        % out of bounds -- silently when close in size, as an access violation
        % when not.
        if format == 1, channels = 4; else, channels = 3; end
        expected = channels * prod(FrameShape()) / 4;
        frame_bytes = size(frames, 1) * size(frames, 2);
        if frame_bytes ~= expected
            error(['frame is %d bytes; inserting into this PLM (N=%d, M=%d) needs %d ' ...
                   'bytes per frame. Bitpack at (N, M) = (%d, %d).'], ...
                   frame_bytes, plm.N, plm.M, expected, plm.N, plm.M);
        end

        res = calllib('plmctrl', 'InsertPLMFrame', frames, size(frames, 3), offset, int32(format));
    end

    function SetFrameSequence(sequence)
        validateattributes(sequence, {'numeric'}, {'vector', 'integer', 'nonnegative'});
        if numel(sequence) < plm.MAX_FRAMES
            error('sequence length must be %d', plm.MAX_FRAMES);
        end
        calllib('plmctrl', 'SetFrameSequence', libpointer('uint64Ptr', uint64(sequence)), numel(sequence));
    end

    function StartSequence(holograms_to_display)
        validateattributes(holograms_to_display, {'numeric'}, {'scalar', 'positive', 'integer'});
        calllib('plmctrl', 'StartSequence', holograms_to_display);
    end

    function StopUI()
        calllib('plmctrl', 'StopUI');
    end

    function PauseUI()
        calllib('plmctrl', 'PauseUI');
    end

    function ResumeUI()
        calllib('plmctrl', 'ResumeUI');
    end

    function SetFrame(frame)
        validateattributes(frame, {'numeric'}, {'scalar', 'nonnegative', 'integer'});
        calllib('plmctrl', 'SetPLMFrame', frame);
    end

    function res = SetPhaseMap(phase_map)
        % VIS phase map: 16 levels x 4 cells = 64 ints
        validateattributes(phase_map, {'numeric'}, {'2d', 'integer'});
        res = calllib('plmctrl', 'SetPhaseMap', libpointer('int32Ptr', int32(transpose(phase_map))));
    end

    function res = SetPhaseMapNIR(phase_map)
        % NIR phase map: 32 levels x 6 cells = 192 ints
        validateattributes(phase_map, {'numeric'}, {'2d', 'integer'});
        res = calllib('plmctrl', 'SetPhaseMapNIR', libpointer('int32Ptr', int32(transpose(phase_map))));
    end

% ---- Bitpacking ----

    function fn = bitpack_fn(base)
        if plm.is_nir
            fn = strrep(base, 'Holograms', 'HologramsNIR');
            fn = strrep(fn, 'AndInsert', 'AndInsertNIR');
        else
            fn = base;
        end
    end

% Note: Nh/Mh (not N/M) below -- nested functions share non-argument variables
% with PLMController's workspace, which already has N and M.

% Create and bit-pack holograms from phase data (CPU).
% phase: single, (N, M, num_patterns), values in [0, 1]
    function frame = BitpackHolograms(phase)
        validateattributes(phase, {'single'}, {'3d'});
        % Tolerate small fp drift from upstream normalization (e.g. mod(x, 2*pi)/(2*pi))
        phase = min(max(phase, 0), 1);

        [Nh, Mh, num_patterns] = phase_dims(phase, false);
        frame = zeros(FrameShapeFor(Nh, Mh), 'uint8');

        [~, ~, frame] = calllib('plmctrl', bitpack_fn('BitpackHolograms'), phase, frame, Nh, Mh, num_patterns);
    end

% Create and bit-pack holograms on the GPU.
% same_phase = true: phase is a single (N, M) plane shared across all 24 holograms.
% Otherwise it is an (N, M, num_patterns) stack.
    function frame = BitpackHologramsGPU(phase, same_phase)
        if nargin < 2, same_phase = false; end
        validateattributes(phase, {'single'}, {'3d'});
        % Tolerate small fp drift from upstream normalization (e.g. mod(x, 2*pi)/(2*pi))
        phase = min(max(phase, 0), 1);

        [Nh, Mh, num_patterns] = phase_dims(phase, same_phase);
        frame = zeros(FrameShapeFor(Nh, Mh), 'uint8');

        [~, ~, frame] = calllib('plmctrl', bitpack_fn('BitpackHologramsGPU'), phase, frame, ...
                                Nh, Mh, num_patterns, logical(same_phase));
    end

% Create and bit-pack holograms on the GPU using user-provided libpointers.
% N/M default to the PLM dimensions and MUST be passed when the buffers behind
% the pointers are sized for anything else: the DLL reads N*M*num_patterns
% floats and writes prod(plm.FrameShapeFor(N, M)) bytes, and pointers carry
% no size for it (or this wrapper) to check against.
    function res = BitpackHologramsGPUPtr(phasePtr, framePtr, num_patterns, same_phase, N, M)
        if nargin < 4 || isempty(same_phase), same_phase = false; end
        if nargin < 5 || isempty(N), N = plm.N; end
        if nargin < 6 || isempty(M), M = plm.M; end
        if ~isa(phasePtr, 'lib.pointer') || ~isa(framePtr, 'lib.pointer')
            error('phasePtr and framePtr must be libpointers (singlePtr / uint8Ptr)');
        end
        validateattributes(num_patterns, {'numeric'}, {'scalar', 'positive', 'integer'});
        if N > plm.N || M > plm.M
            error(['(N, M) = (%d, %d) exceeds the GPU buffers the DLL allocated ' ...
                   'for (%d, %d) at StartUI'], N, M, plm.N, plm.M);
        end

        res = calllib('plmctrl', bitpack_fn('BitpackHologramsGPU'), phasePtr, framePtr, ...
                      N, M, num_patterns, logical(same_phase));
    end

% Bitpack on GPU and insert directly into the PLM frame buffer at `offset`.
    function res = BitpackAndInsertGPU(phase, offset, same_phase)
        if nargin < 3, same_phase = false; end
        validateattributes(phase, {'single'}, {'3d'});
        validateattributes(offset, {'numeric'}, {'scalar', 'nonnegative', 'integer'});
        % Tolerate small fp drift from upstream normalization (e.g. mod(x, 2*pi)/(2*pi))
        phase = min(max(phase, 0), 1);

        [Nh, Mh, num_patterns] = phase_dims(phase, same_phase);
        if Nh ~= plm.N || Mh ~= plm.M
            % The frame is read back as a dense (N, M) raster, but the sequence
            % buffer and the display expect the panel-sized layout.
            error(['phase is (N, M) = (%d, %d); inserting needs the PLM dimensions ' ...
                   '(%d, %d). Use BitpackHologramsGPU to bitpack smaller.'], Nh, Mh, plm.N, plm.M);
        end

        res = calllib('plmctrl', bitpack_fn('BitpackAndInsertGPU'), phase, Nh, Mh, ...
                      num_patterns, offset, logical(same_phase));
    end

% ---- PLM USB configuration ----

    function res = SetSource(source, portWidth)
        validateattributes(source, {'numeric'}, {'scalar', 'nonnegative', 'integer'});
        validateattributes(portWidth, {'numeric'}, {'scalar', 'nonnegative', 'integer'});
        res = calllib('plmctrl', 'SetSource', uint32(source), uint32(portWidth));
        if res == -1
            error('SetSource failed');
        end
    end

    function res = SetPortSwap(port, swap)
        validateattributes(port, {'numeric'}, {'scalar', 'nonnegative', 'integer'});
        validateattributes(swap, {'numeric'}, {'scalar', 'nonnegative', 'integer'});
        res = calllib('plmctrl', 'SetPortSwap', uint32(port), uint32(swap));
        if res == -1
            error('SetPortSwap failed');
        end
    end

    function res = SetConnectionType(connection_type)
        % 0 to disable, 1 for HDMI, 2 for DisplayPort
        validateattributes(connection_type, {'numeric'}, {'scalar', 'integer'});
        fprintf("Setting connection to %d\n", connection_type);
        res = calllib('plmctrl', 'SetConnectionType', int32(connection_type));
        if res == -1
            error('SetConnectionType failed');
        end
    end

    function res = SetVideoPatternMode()
        fprintf("Setting Video Pattern Mode\n");
        res = calllib('plmctrl', 'SetVideoPatternMode');
        if res == -1
            error('SetVideoPatternMode failed');
        end
    end

    function res = UpdateLUT(play_mode, connection_type)
        % Bit lookup-table of the PLM controller (not the phase LUT -- see SetLUT)
        validateattributes(play_mode, {'numeric'}, {'scalar', 'integer', '>=', 0, '<=', 1});
        validateattributes(connection_type, {'numeric'}, {'scalar', 'integer', '>', 0, '<=', 2});

        fprintf("Updating bit lookup-table\n");
        res = calllib('plmctrl', 'UpdateLUT', int32(play_mode), int32(connection_type));
        if res == -1
            error('UpdateLUT failed');
        end
    end

% Set pixel mode: 1 for Single Pixel (HDMI), 2 for Dual Pixel (DisplayPort)
    function SetPixelMode(connection_type)
        validateattributes(connection_type, {'numeric'}, {'scalar', 'integer'});
        if connection_type == 1
            fprintf('Setting pixel mode to HDMI\n');
        else
            fprintf('Setting pixel mode to DisplayPort\n');
        end
        res = calllib('plmctrl', 'SetPortConfig', int32(connection_type));
        if res == -1
            error('SetPortConfig failed');
        end
    end

    function res = Configure(play_mode, connection_type)
        validateattributes(play_mode, {'numeric'}, {'scalar', 'integer', '>=', 0, '<=', 1});
        validateattributes(connection_type, {'numeric'}, {'scalar', 'integer', '>', 0, '<=', 2});

        % Set source to Parallel RGB (0) and port width to 24 bits (1)
        SetSource(0, 1);

        % Set port swap for ports 0 and 1 to ABC -> ABC (0)
        SetPortSwap(0, 0);
        SetPortSwap(1, 0);

        SetPixelMode(connection_type);

        if GetConnectionType() ~= 1
            SetConnectionType(connection_type);
            pause(5.5);
        end

        % Set video pattern mode
        SetVideoPatternMode();
        pause(2.0);

        % Update LUT with play mode and connection type
        UpdateLUT(play_mode, connection_type);

        res = 0; % Success
    end

% Function to cleanup and unload the PLM library
    function cleanup()
        calllib('plmctrl', 'StopUI');
        if libisloaded('plmctrl')
            unloadlibrary('plmctrl');
        end
    end
end

function [pos, opts] = split_args(args)
% Split args into leading positional values and trailing 'Name', Value pairs.
% A name is any char/string followed by a value, once all positionals are numeric
% (dll_path is the only char positional, and it always comes first).
pos = {};
k = 1;
while k <= numel(args)
    a = args{k};
    is_name = (ischar(a) || isstring(a)) && any(strcmpi(char(a), ...
        {'MAX_FRAMES', 'nir_variant', 'dll_path', 'header_path', 'x0', 'y0'}));
    if is_name
        break;
    end
    pos{end+1} = a; %#ok<AGROW>
    k = k + 1;
end
opts = args(k:end);
if mod(numel(opts), 2) ~= 0
    error('PLMController: options must be ''Name'', Value pairs');
end
end
