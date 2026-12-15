% Written by J. C. A. Rocha
% Date: 25/Jun/2025
% Queries: jd964@exeter.ac.uk
%
% MATLAB counterpart of python_example_vis.ipynb / python_example_nir.ipynb.
% Run this code section by section.

clearvars;

addpath('../');      % plmctrl.h
addpath('../bin/');  % plmctrl.dll

MAX_FRAMES = 120; % Max RGB frames stored in plmctrl's memory. Each frame holds 24 holograms -- limited by your RAM.

% PLM model: '.67VIS', '.67NIRalpha' or '.67NIRgamma'.
% The model sets the dimensions (VIS: 1358 x 800, NIR: 904 x 800) and, for NIR, the LUT variant.
% Bitpacking dispatches VIS/NIR automatically, so the rest of this script is the same for all models.
model = '.67VIS';

% Offset of the PLM virtual monitor. (0, 0) is the top-left corner of your main screen.
% ( x0 = 2560, y0 = 0 ) puts the PLM monitor to the right of a QHD main screen.
x0 = 2560;
y0 = 0;

dll_path = '../bin/plmctrl.dll';

plm = PLMController(model, dll_path, x0, y0, 'MAX_FRAMES', MAX_FRAMES);

% Pull dimensions back from the controller
N = plm.N;
M = plm.M;
fprintf('PLM dimensions: N=%d, M=%d, is_nir=%d, nir_variant=%s\n', N, M, plm.is_nir, plm.GetNIRVariant());

%% Start the UI
plm.SetWindowed(true);     % Debug only -- suggested while testing. Use false for real experiments.
plm.ShowDebugPanel(true);  % Shows current frame, hologram, and PLM status. Highly recommended.

% If you're using DisplayPort you must configure the PLM before starting the UI;
% with HDMI you can do it either before or after.
plm.StartUI();

% plm.Open(); % Opens USB comms with the PLM. After this you can call functions that change PLM settings.

%% Start reading from the screen in the configured mode. plm.Stop() to halt playback.
plm.Play();

%% Configure the PLM for HDMI
% Configure the PLM only once per boot. Run these sections one by one, leaving a
% short pause between commands. (plm.Configure(play_mode, connection_type) does all of it.)
HDMI = 1;
DisplayPort = 2;

PlayOnce = 0;
Continuous = 1;

play_mode = Continuous;
connection_type = HDMI;

%% Set source to Parallel RGB (0) and port width to 24 bits (1)
plm.SetSource(0, 1);
%% Set port swap for ports 0 and 1 to ABC -> ABC
plm.SetPortSwap(0, 0);
plm.SetPortSwap(1, 0);
%% Set Pixel Mode. 1 for HDMI (Single Pixel), 2 for DisplayPort (Dual Pixel)
plm.SetPixelMode(connection_type);
%% Lock the PLM to the video stream -- wait ~3 s after this
plm.SetConnectionType(connection_type);
%% Set video pattern mode (used for reading the video stream) -- wait ~3 s after this
plm.SetVideoPatternMode();
%% Update the bit lookup-table with the play mode and connection type
plm.UpdateLUT(play_mode, connection_type);

%% Replace the phase LUT of the active mode  [optional]
% Shape depends on the mode: [1 17] VIS, [1 32] NIR gamma, [2 32] NIR alpha (row 1 odd, row 2 even columns).
% Applies to holograms bitpacked from now on. plm.ResetLUTs() restores the built-in values.
lut_shape = plm.LUTShape();
fprintf('LUT shape: [%s]\n', num2str(lut_shape));
default_lut = plm.GetLUT();

linear_lut = repmat(single(linspace(0, 1, lut_shape(2))), lut_shape(1), 1);
plm.SetLUT(linear_lut);

figure(2); clf;
plot(default_lut.', 'o-'); hold on;
plot(plm.GetLUT().', 's--'); hold off;
xlabel('phase level'); ylabel('normalised phase');
legend('default', 'linear');

%% Bitpack and insert a single frame (quadrant phase)
% MATLAB phase convention is (N, M, numHolograms) -- column-major, matching the
% (numHolograms, M, N) row-major layout used by the Python examples.
phase = zeros(N, M, 24, 'single');
phase(1:N/2,     1:M/2,     :) = 0.0;
phase(N/2+1:end, 1:M/2,     :) = 0.2;
phase(1:N/2,     M/2+1:end, :) = 0.3;
phase(N/2+1:end, M/2+1:end, :) = 0.9;

figure(3); imagesc(phase(:,:,1).'); axis image; colorbar;

frame = plm.BitpackHologramsGPU(phase);
offset = 0;
format = 1; % 0 = RGB, 1 = RGBA. BitpackHologramsGPU outputs an RGBA frame.
plm.InsertFrames(frame, offset, format);
plm.SetFrame(offset);

%% Bitpack and insert one frame at a time (phase ramps, GPU, fastest)
% BitpackAndInsertGPU bitpacks on the GPU and writes straight into the PLM buffer.
numHolograms = 24;

for i = 0:MAX_FRAMES-1
    a = linspace(0, i * 2 + 1, N)';     % ramp along N
    b = linspace(0, 0,         M);      % flat along M
    ph = mod(a + b, 1);                 % (N, M)
    phase = repmat(single(ph), 1, 1, numHolograms);

    plm.BitpackAndInsertGPU(phase, i);
end

%% Bitpack every frame first, then insert them all at once (user-provided pointers)
numHolograms = 24;
frame_set = zeros([plm.FrameShape(), MAX_FRAMES], 'uint8');
framePtr = libpointer('uint8Ptr', zeros(plm.FrameShape(), 'uint8'));

for j = 1:MAX_FRAMES
    a = linspace(0, 0,         N)';
    b = linspace(0, j * 2 + 1, M);
    ph = mod(a + b, 1);
    phase = repmat(single(ph), 1, 1, numHolograms);

    phasePtr = libpointer('singlePtr', phase);
    plm.BitpackHologramsGPUPtr(phasePtr, framePtr, numHolograms);
    frame_set(:,:,j) = framePtr.Value;
end

% Upload all frames to the PLM memory starting at index 0 (= offset)
offset = 0;
format = 1; % 1 = RGBA, 0 = RGB
plm.InsertFrames(frame_set, offset, format);
plm.SetFrame(offset);

%% Bitpack holograms smaller than the PLM (not insertable, e.g. for inspection)
% Size the output buffer from the hologram's (N, M), not the PLM's, and pass N/M explicitly.
numHolograms = 24;
N_h = 400;
M_h = 400;
small_frames = zeros([plm.FrameShapeFor(N_h, M_h), 10], 'uint8');
framePtr = libpointer('uint8Ptr', zeros(plm.FrameShapeFor(N_h, M_h), 'uint8'));

for j = 1:10
    a = linspace(0, 0,         N_h)';
    b = linspace(0, j * 2 + 1, M_h);
    ph = mod(a + b, 1);
    phasePtr = libpointer('singlePtr', repmat(single(ph), 1, 1, numHolograms));

    plm.BitpackHologramsGPUPtr(phasePtr, framePtr, numHolograms, false, N_h, M_h);
    small_frames(:,:,j) = framePtr.Value;
end

%% Multiple holograms with random wedge (blazed grating) phases
[x, y] = ndgrid(linspace(-1, 1, N), linspace(-M/N, M/N, M)); % x, y are (N, M)
wedge = @(alpha, beta) alpha*x + beta*y;

numHolograms = 24;
phase = zeros(N, M, numHolograms, 'single');

for j = 0:MAX_FRAMES-1
    fprintf("MATLAB: Generating bitpacked hologram #%d\n", j + 1);
    for i = 1:numHolograms
        alpha = 50.0 * (rand() - 0.5);
        beta  = 50.0 * (rand() - 0.5);
        phase(:,:,i) = mod(wedge(alpha, beta), 2*pi) / (2*pi);
    end

    plm.BitpackAndInsertGPU(phase, j);
end

%% Display the inserted frames as a looping sequence
sequence = 0:MAX_FRAMES-1;
plm.SetFrameSequence(sequence);
plm.StartSequence(MAX_FRAMES);

%% Visualize a bitpacked frame
% This MATLAB figure and the second screen should match (otherwise something is wrong).
% Reassemble the RGB image from the RGBA frame (W, H) -> (H, W/4, 3).
A = frame';
RGB = zeros(size(A, 1), size(A, 2)/4, 3);
RGB(:,:,1) = A(:, 1:4:end);
RGB(:,:,2) = A(:, 2:4:end);
RGB(:,:,3) = A(:, 3:4:end);

figure(1);
imshow(RGB/255);
set(gca, 'Position', [0.1, 0.1, 0.8, 0.8])

%% NIR PLM notes
% For a 0.67" NIR PLM set model = '.67NIRalpha' or '.67NIRgamma' at the top.
%   - plm.SetNIRVariant('alpha' | 'gamma') switches the LUT variant at runtime.
%   - The NIR phase map is 32 x 6: plm.SetPhaseMapNIR(...) instead of plm.SetPhaseMap(...).
%   - The NIR bitpacked frame is 4*(3N+4) x 2M; the VIS frame is 4*2N x 2M (see plm.FrameShape()).
% Everything else (phase generation, bitpacking, insertion, sequencing) is identical.

%% Close the UI and unload the library from MATLAB's memory
plm.Cleanup();
