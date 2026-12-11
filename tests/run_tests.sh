#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GOZEN_SRC="${1:-$(cd "$REPO_DIR/.." && pwd)/gozen/src}"

if [ ! -f "$GOZEN_SRC/project.godot" ]; then
	echo "Usage: $0 /path/to/gozen/src"
	echo "Could not find GoZen project at: $GOZEN_SRC"
	exit 1
fi

TMP_ROOT="$(mktemp -d /tmp/gozen_modules_test.XXXXXX)"
trap 'rm -rf "$TMP_ROOT"' EXIT

echo "=== 1. Packing all modules ==="
(cd "$REPO_DIR" && godot --headless --script export_all.gd)

echo "=== 2. Static checks ==="
python3 - "$REPO_DIR" <<'PY'
import pathlib, re, sys

repo = pathlib.Path(sys.argv[1])
errors = []

# Verify every %UniqueName in .gd exists with unique_name_in_owner = true in its .tscn
pairs = [
    ("GoSprite/module/Scripts/AsepritePanel.gd", "GoSprite/module/Scenes/AsepritePanel.tscn"),
    ("GoSprite/module/Scripts/AsepriteProperties.gd", "GoSprite/module/Scenes/AsepriteProperties.tscn"),
    ("GozenAudio/module/Scripts/AudioAIPanel.gd", "GozenAudio/module/Scenes/AudioAIPanel.tscn"),
    ("GozenDev/module/Scripts/DevSuitePanel.gd", "GozenDev/module/Scenes/DevSuitePanel.tscn"),
    ("GozenKey/module/Scripts/CorridorKeyPanel.gd", "GozenKey/module/Scenes/CorridorKeyPanel.tscn"),
    ("GozenTheme/module/Scripts/ThemeMakerPanel.gd", "GozenTheme/module/Scenes/ThemeMakerPanel.tscn"),
]
for gd_rel, tscn_rel in pairs:
    uniques, cur = set(), None
    for line in (repo / tscn_rel).read_text().splitlines():
        m = re.match(r'\[node name="([^"]+)"', line)
        if m:
            cur = m.group(1)
        elif "unique_name_in_owner = true" in line and cur:
            uniques.add(cur)
    for ref in sorted(set(re.findall(r"%([A-Z][A-Za-z0-9_]*)", (repo / gd_rel).read_text()))):
        if ref not in uniques:
            errors.append(f"{gd_rel}: %{ref} missing unique_name_in_owner in {tscn_rel}")

# Verify embedded worker.py in KeyJobRunner.gd compiles cleanly
runner_src = (repo / "GozenKey/module/Scripts/KeyJobRunner.gd").read_text()
m = re.search(r'func _get_worker_python_source\(\) -> String:\s+return """(.*?)"""', runner_src, re.S)
if not m:
    errors.append("KeyJobRunner.gd: could not find _get_worker_python_source()")
else:
    compile(m.group(1), "worker.py", "exec")

if errors:
    for e in errors:
        print("STATIC FAIL:", e, file=sys.stderr)
    sys.exit(1)
print("Static checks: PASS")
PY

echo "=== 3. Preparing isolated test environment ==="
CFG_DIR="$TMP_ROOT/cfg"
MOD_DIR="$CFG_DIR/gozen/modules"
WORK_DIR="$TMP_ROOT/work"
mkdir -p "$MOD_DIR" "$WORK_DIR"
cp "$REPO_DIR"/build/*.gzmodule "$MOD_DIR/"

python3 - "$MOD_DIR" "$CFG_DIR/gozen/modules_config.json" <<'PY'
import hashlib, json, pathlib, sys
mod_dir = pathlib.Path(sys.argv[1])
cfg = {}
for p in sorted(mod_dir.glob("*.gzmodule")):
    cfg[p.name] = {
        "name": p.name,
        "enabled": True,
        "md5": hashlib.md5(p.read_bytes()).hexdigest(),
    }
pathlib.Path(sys.argv[2]).write_text(json.dumps(cfg, indent="\t") + "\n")
PY

if command -v ffmpeg >/dev/null 2>&1; then
	ffmpeg -y -v error -f lavfi -i testsrc=duration=4:size=320x180:rate=30 -c:v libx264 -pix_fmt yuv420p "$WORK_DIR/clip_a.mp4"
	ffmpeg -y -v error -f lavfi -i smptebars=duration=4:size=320x180:rate=30 -c:v libx264 -pix_fmt yuv420p "$WORK_DIR/clip_b.mp4"

	# Verify worker.py extract_media keeps preview frame and full-clip CFR slice aligned on a VFR video
	python3 - "$REPO_DIR" "$WORK_DIR" <<'PY'
import importlib.util, pathlib, re, subprocess, sys
repo, work = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
src = (repo / "GozenKey/module/Scripts/KeyJobRunner.gd").read_text()
worker_code = re.search(r'func _get_worker_python_source\(\) -> String:\s+return """(.*?)"""', src, re.S).group(1)
worker_py = work / "worker_check.py"
worker_py.write_text(worker_code)
spec = importlib.util.spec_from_file_location("worker_check", str(worker_py))
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

# Build a VFR mp4 (slow timestamps in first half, fast in second half)
vfr_mp4 = work / "vfr_test.mp4"
subprocess.run([
    "ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=duration=3:size=160x90:rate=30",
    "-vf", "setpts='if(lt(N,30),N*0.05/TB,1.5/TB+(N-30)*0.02/TB)'",
    "-fps_mode", "passthrough", "-c:v", "libx264", "-pix_fmt", "yuv420p", str(vfr_mp4),
], check=True)

start_f, num_f, fps = 5, 50, 30.0
slice_mp4 = work / "vfr_slice.mp4"
mod.extract_media("ffmpeg", str(vfr_mp4), start_f, num_f, slice_mp4, True, fps)

def raw_rgb(path):
    return subprocess.check_output(["ffmpeg", "-v", "error", "-i", str(path), "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])

def frame_diff(a, b):
    assert len(a) == len(b) and len(a) > 0
    return sum(abs(x - y) for x, y in zip(a, b)) / len(a)

for check_f in (15, 42):
    prev_png = work / f"vfr_prev_{check_f}.png"
    mod.extract_media("ffmpeg", str(vfr_mp4), check_f, 1, prev_png, False, fps)
    raw_prev = raw_rgb(prev_png)
    k = check_f - start_f
    diffs = {}
    for off in (-1, 0, 1):
        out_png = work / f"vfr_slice_{check_f}_{off}.png"
        subprocess.run([
            "ffmpeg", "-y", "-v", "error", "-i", str(slice_mp4),
            "-vf", f"select=eq(n\\,{k + off})", "-vframes", "1", str(out_png),
        ], check=True)
        diffs[off] = frame_diff(raw_prev, raw_rgb(out_png))
    assert diffs[0] < 8.0 and diffs[0] < diffs[-1] and diffs[0] < diffs[1], (
        f"VFR frame mismatch at f={check_f} (k={k}): diffs={diffs}"
    )
print("VFR hint-to-video sync check: PASS (0-frame drift in slow and fast VFR regions)")
PY
else
	echo "Warning: ffmpeg not found; GoZen Key video clip tests will be skipped."
fi

echo "=== 4. Running GPU shader render verification ==="
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
	echo "SKIPPED: no display available (GPU render test needs a window)."
else
GPU_TSCN="$TMP_ROOT/gpu_runner.tscn"
cat > "$GPU_TSCN" <<EOF
[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="$REPO_DIR/tests/gpu_shader_test.gd" id="1"]

[node name="GozenDevGpuShaderTest" type="Node"]
script = ExtResource("1")
EOF
GPU_LOG="$TMP_ROOT/gpu.log"
set +e
XDG_CONFIG_HOME="$CFG_DIR" timeout 30 godot --path "$GOZEN_SRC" "$GPU_TSCN" > "$GPU_LOG" 2>&1
GPU_EXIT=$?
set -e
grep -E "(--- |\[PASS\]|\[FAIL\]|GPU Shader|SKIPPED)" "$GPU_LOG" || true
if [ "$GPU_EXIT" -ne 0 ]; then
	echo "GPU shader render verification failed (exit $GPU_EXIT). Tail of log:"
	tail -n 30 "$GPU_LOG"
	exit "$GPU_EXIT"
fi
fi

echo "=== 5. Running live GoZen E2E test suite ==="
RUNNER_TSCN="$TMP_ROOT/runner.tscn"
cat > "$RUNNER_TSCN" <<EOF
[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="$REPO_DIR/tests/test_suite.gd" id="1"]

[node name="GozenModulesTestSuite" type="Node"]
script = ExtResource("1")
EOF

LOG_FILE="$TMP_ROOT/godot.log"
set +e
XDG_CONFIG_HOME="$CFG_DIR" GOZEN_TEST_DIR="$WORK_DIR" \
	timeout 60 godot --path "$GOZEN_SRC" "$RUNNER_TSCN" --headless > "$LOG_FILE" 2>&1
EXIT_CODE=$?
set -e

grep -E "(=== |--- |\[PASS\]|\[FAIL\]|FAILURES:)" "$LOG_FILE" || true

MOD_ERRORS="$(grep -n -E "(SCRIPT ERROR|ERROR:|WARNING:).*modules/(gosprite|gozen_audio|gozen_dev|gozen_key|gozen_theme)" "$LOG_FILE" || true)"
if [ -n "$MOD_ERRORS" ]; then
	echo "=== Module warnings/errors detected ==="
	echo "$MOD_ERRORS"
	exit 1
fi

if [ "$EXIT_CODE" -ne 0 ]; then
	echo "Test suite failed (exit $EXIT_CODE). Tail of log:"
	tail -n 40 "$LOG_FILE"
	exit "$EXIT_CODE"
fi
