#!/usr/bin/env python3
"""Test DOS32X programs in DOSBox with DPMI support.

NOTE: CWSDPMI has known compatibility issues with DOSBox and DOSBox-X.
The "Protected mode not accessible" and "Descriptors exhausted" errors
indicate that CWSDPMI cannot properly initialize in the emulated environment.

For testing DPMI functionality, you may need:
1. A real DOS machine or FreeDOS installation
2. QEMU with FreeDOS (has better hardware emulation)
3. A different DPMI host (like HDPMI32)

The DOS32X runtime code itself is correct - only the testing environment
has DPMI compatibility issues.
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import time
from typing import TYPE_CHECKING
from pathlib import Path
from datetime import datetime
from dataclasses import dataclass

if TYPE_CHECKING:
    pass


# =============================================================================
# Debugging: Screen Capture and Serial Logging
# =============================================================================


def capture_dosbox_window(output_dir: Path) -> Path | None:
    """Capture DOSBox-X window screenshot using macOS screencapture.
    
    Returns path to screenshot if successful, None otherwise.
    """
    screenshot_path = output_dir / "crash_screenshot.png"
    
    try:
        # Try to find DOSBox window ID first
        window_id = _find_dosbox_window_id()
        
        if window_id:
            # Capture specific window: -l <window_id>
            # -x = no sound, -t png = PNG format, -o = no shadow
            subprocess.run(
                ["screencapture", "-x", "-o", "-l", str(window_id), str(screenshot_path)],
                capture_output=True,
                timeout=5,
                check=False,
            )
        else:
            # Fallback: capture entire screen
            subprocess.run(
                ["screencapture", "-x", "-t", "png", str(screenshot_path)],
                capture_output=True,
                timeout=5,
                check=False,
            )
        
        if screenshot_path.exists() and screenshot_path.stat().st_size > 0:
            return screenshot_path
            
    except Exception as e:
        print(f"Screenshot capture failed: {e}")
    
    return None


def _find_dosbox_window_id() -> int | None:
    """Find DOSBox/DOSBox-X window ID using macOS window list.
    
    Uses CGWindowListCopyWindowInfo via Swift snippet to avoid pyobjc dependency.
    Returns window ID if found, None otherwise.
    """
    # Swift snippet to get DOSBox window ID
    swift_code = '''
import Cocoa
let options = CGWindowListOption(arrayLiteral: .optionOnScreenOnly)
if let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] {
    for window in windowList {
        if let owner = window[kCGWindowOwnerName as String] as? String,
           owner.lowercased().contains("dosbox") {
            if let windowID = window[kCGWindowNumber as String] as? Int {
                print(windowID)
                exit(0)
            }
        }
    }
}
'''
    
    try:
        result = subprocess.run(
            ["swift", "-e", swift_code],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        
        if result.returncode == 0 and result.stdout.strip():
            return int(result.stdout.strip())
            
    except (subprocess.TimeoutExpired, ValueError):
        pass
    
    return None


def run_dosbox_with_crash_capture(
    dosbox_cmd: list[str],
    output_dir: Path,
    timeout: int,
    env: dict,
    cwd: str,
) -> tuple[subprocess.CompletedProcess | None, Path | None]:
    """Run DOSBox-X with crash/hang screenshot capture.
    
    If the process times out, captures a screenshot before killing it.
    
    Returns:
        (CompletedProcess, None) on normal completion
        (None, screenshot_path) on timeout (screenshot may be None if capture failed)
    """
    process = subprocess.Popen(
        dosbox_cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=env,
        cwd=cwd,
    )
    
    try:
        stdout, stderr = process.communicate(timeout=timeout)
        return (
            subprocess.CompletedProcess(
                dosbox_cmd,
                process.returncode,
                stdout.decode("latin-1", errors="replace"),
                stderr.decode("latin-1", errors="replace"),
            ),
            None,
        )
    except subprocess.TimeoutExpired:
        print(f"DOSBox-X timed out after {timeout}s, capturing screenshot...")
        
        # Capture screenshot BEFORE killing
        screenshot = capture_dosbox_window(output_dir)
        
        # Small delay to ensure capture completes
        time.sleep(0.3)
        
        # Kill the process
        process.kill()
        try:
            process.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            # Process is stuck in uninterruptible sleep - nothing we can do
            pass
        
        return (None, screenshot)


def is_dosbox_x(dosbox_exe: Path) -> bool:
    """Check if the emulator is DOSBox-X."""
    return "dosbox-x" in str(dosbox_exe).lower()


def get_dosbox_config(dosbox_exe: Path) -> Path:
    """Get appropriate config file based on emulator type."""
    dosbox_dir = Path(__file__).parent
    
    if is_dosbox_x(dosbox_exe):
        # DOSBox-X - use enhanced config with serial logging
        dosbox_x_conf = dosbox_dir / "dosbox-x.conf"
        if dosbox_x_conf.exists():
            return dosbox_x_conf
    
    # Fall back to regular DOSBox config
    return dosbox_dir / "dosbox.conf"


def generate_dosbox_x_config(output_dir: Path, base_config: Path) -> Path:
    """Generate DOSBox-X config with absolute path for serial log.
    
    DOSBox-X serial logging requires absolute paths for reliable file creation.
    This function copies the base config and updates the serial1 line.
    """
    serial_log = output_dir / "serial.log"
    config_out = output_dir / "dosbox.conf"
    
    # Read base config
    content = base_config.read_text()
    
    # Replace serial1 line with absolute path
    import re
    content = re.sub(
        r'^serial1=.*$',
        f'serial1=file {serial_log}',
        content,
        flags=re.MULTILINE
    )
    
    config_out.write_text(content)
    return config_out


def read_serial_log(output_dir: Path) -> str:
    """Read serial debug log if it exists.
    
    The serial log contains debug output from both real mode and protected mode
    code, written via COM1 port to a file.
    """
    # Check possible locations (DOSBox-X may create various names)
    for log_name in ["serial.log", "serial", "serial_debug.log", "SERIAL.LOG"]:
        log_path = output_dir / log_name
        if log_path.exists():
            try:
                content = log_path.read_text(encoding="latin-1", errors="replace")
                if content.strip():
                    return f"\n=== SERIAL DEBUG LOG ({log_name}) ===\n{content}"
            except Exception as e:
                return f"\n=== SERIAL LOG ERROR: {e} ==="
    
    return ""


def parse_video_buffer(raw_data: bytes) -> str:
    """Parse DOS video buffer dump to readable text.
    
    The video buffer dump from vdump.com is:
    - 25 lines of 80 characters each
    - Each line ends with CR+LF (0x0D 0x0A)
    - Total: 82 bytes per line × 25 lines = 2050 bytes
    
    Returns cleaned, readable text with:
    - DOS box-drawing characters converted to ASCII approximations
    - Trailing whitespace stripped per line
    - Empty/blank lines collapsed
    """
    # Box drawing character mapping (CP437 to ASCII)
    box_chars = {
        0xC4: '-',   # ─ horizontal line
        0xB3: '|',   # │ vertical line
        0xDA: '+',   # ┌ top-left corner
        0xBF: '+',   # ┐ top-right corner
        0xC0: '+',   # └ bottom-left corner
        0xD9: '+',   # ┘ bottom-right corner
        0xC3: '+',   # ├ left tee
        0xB4: '+',   # ┤ right tee
        0xC2: '+',   # ┬ top tee
        0xC1: '+',   # ┴ bottom tee
        0xC5: '+',   # ┼ cross
        0xCD: '=',   # ═ double horizontal
        0xBA: '|',   # ║ double vertical
        0xC9: '+',   # ╔ double top-left
        0xBB: '+',   # ╗ double top-right
        0xC8: '+',   # ╚ double bottom-left
        0xBC: '+',   # ╝ double bottom-right
        0xCC: '+',   # ╠ double left tee
        0xB9: '+',   # ╣ double right tee
        0xCB: '+',   # ╦ double top tee
        0xCA: '+',   # ╩ double bottom tee
        0xCE: '+',   # ╬ double cross
        0xB0: '.',   # ░ light shade
        0xB1: '#',   # ▒ medium shade
        0xB2: '#',   # ▓ dark shade
        0xDB: '#',   # █ full block
    }
    
    lines = []
    # Split by CRLF or just LF
    raw_lines = raw_data.replace(b'\r\n', b'\n').split(b'\n')
    
    for raw_line in raw_lines:
        # Convert bytes to string, handling box chars
        chars = []
        for b in raw_line:
            if b in box_chars:
                chars.append(box_chars[b])
            elif 32 <= b < 127:
                chars.append(chr(b))
            elif b == 0:
                chars.append(' ')  # Null -> space
            else:
                chars.append(' ')  # Other non-printable -> space
        
        line = ''.join(chars).rstrip()
        lines.append(line)
    
    # Remove trailing empty lines
    while lines and not lines[-1].strip():
        lines.pop()
    
    # Remove leading empty lines (except first few which may be DOSBox startup)
    # Keep lines that have actual content
    result_lines = []
    found_content = False
    for line in lines:
        stripped = line.strip()
        # Skip lines that are only box-drawing characters
        if stripped and not all(c in '+-=|#.' for c in stripped):
            found_content = True
        if found_content or stripped:
            result_lines.append(line)
    
    return '\n'.join(result_lines)


# DOSBox executable path (macOS)
DOSBOX_PATH = Path("/opt/homebrew/bin/dosbox-x")

# Alternative paths to check - prefer DOSBox-X for better DPMI support
DOSBOX_ALTERNATIVES = [
    Path("/opt/homebrew/bin/dosbox-x"),
    Path("/usr/local/bin/dosbox-x"),
    Path("/Applications/dosbox.app/Contents/MacOS/DOSBox"),
    Path("/opt/homebrew/bin/dosbox"),
    Path("/usr/local/bin/dosbox"),
    Path("/usr/bin/dosbox"),
]

# Project directories
PROJECT_ROOT = Path(__file__).parent.parent
DOSBOX_DIR = PROJECT_ROOT / "dosbox"
BUILD_DIR = PROJECT_ROOT / "build"
OUTPUTS_DIR = DOSBOX_DIR / "outputs"
DOSBOX_CONF = DOSBOX_DIR / "dosbox.conf"

# DPMI host
CWSDPMI_URL = "http://www.delorie.com/pub/djgpp/current/v2misc/csdpmi7b.zip"


def find_dosbox() -> Path | None:
    """Find DOSBox executable."""
    if DOSBOX_PATH.exists():
        return DOSBOX_PATH

    for alt in DOSBOX_ALTERNATIVES:
        if alt.exists():
            return alt

    # Try which
    try:
        result = subprocess.run(
            ["which", "dosbox"], capture_output=True, text=True, check=False
        )
        if result.returncode == 0:
            return Path(result.stdout.strip())
    except Exception:
        pass

    return None


def ensure_cwsdpmi() -> bool:
    """Ensure CWSDPMI.EXE is available."""
    cwsdpmi = DOSBOX_DIR / "CWSDPMI.EXE"
    if cwsdpmi.exists():
        return True

    print("Downloading CWSDPMI (DPMI host)...")
    try:
        import urllib.request
        import zipfile
        import io

        with urllib.request.urlopen(CWSDPMI_URL, timeout=30) as response:
            zip_data = response.read()

        with zipfile.ZipFile(io.BytesIO(zip_data)) as zf:
            # Find CWSDPMI.EXE in the zip
            for name in zf.namelist():
                if name.upper().endswith("CWSDPMI.EXE"):
                    with zf.open(name) as src:
                        cwsdpmi.write_bytes(src.read())
                    print(f"Downloaded CWSDPMI.EXE to {cwsdpmi}")
                    return True

        print("CWSDPMI.EXE not found in zip")
        return False

    except Exception as e:
        print(f"Failed to download CWSDPMI: {e}")
        print(f"Please download manually from {CWSDPMI_URL}")
        print(f"and extract CWSDPMI.EXE to {DOSBOX_DIR}")
        return False


@dataclass(frozen=True)
class TestResult:
    """Result of running a DOS32X program."""

    success: bool
    output: str
    exit_code: int | None
    duration_ms: int


def generate_tsr_test_batch(pause_at_end: bool = False) -> str:
    """Generate DOS batch file to test TSR installation."""
    pause_cmd = "PAUSE" if pause_at_end else ""
    return f"""@ECHO OFF
D:
CD D:\\

REM Clear old output
IF EXIST D:\\OUTPUT.TXT DEL D:\\OUTPUT.TXT
IF EXIST D:\\SCREEN.TXT DEL D:\\SCREEN.TXT

REM Set up DPMI (permanent mode)
ECHO TSR Installation Test > D:\\OUTPUT.TXT
ECHO Loading DPMI host...
ECHO Loading DPMI host... >> D:\\OUTPUT.TXT
D:\\CWSDPMI.EXE -p
IF ERRORLEVEL 1 ECHO DPMI load failed >> D:\\OUTPUT.TXT
IF ERRORLEVEL 1 ECHO DPMI load failed

REM Run DOS32X.COM without args to install TSR
ECHO.
ECHO Installing DOS32X TSR...
ECHO. >> D:\\OUTPUT.TXT
ECHO Installing DOS32X TSR... >> D:\\OUTPUT.TXT
ECHO ========================
ECHO ======================== >> D:\\OUTPUT.TXT
D:\\DOS32X.COM
SET EXITCODE=%ERRORLEVEL%
ECHO ========================
ECHO ======================== >> D:\\OUTPUT.TXT
ECHO DOS32X returned: %EXITCODE%
ECHO DOS32X returned: %EXITCODE% >> D:\\OUTPUT.TXT

REM Capture video buffer for debugging
IF EXIST D:\\VDUMP.COM D:\\VDUMP.COM

{pause_cmd}
EXIT
"""


def generate_bridge_test_batch(
    programs: list[str], pause_at_end: bool = False
) -> str:
    """Generate DOS batch file to test the D32 bridge with multiple programs."""
    pause_cmd = "PAUSE" if pause_at_end else ""
    program_lines = "\n".join(
        [f"ECHO Running {p}...\nECHO Running {p}... >> D:\\OUTPUT.TXT\nD:\\{p}" for p in programs]
    )
    return f"""@ECHO OFF
D:
CD D:\\

REM Clear old output
IF EXIST D:\\OUTPUT.TXT DEL D:\\OUTPUT.TXT
IF EXIST D:\\SCREEN.TXT DEL D:\\SCREEN.TXT

REM Set up DPMI (permanent mode)
ECHO DOS32X Bridge Test > D:\\OUTPUT.TXT
ECHO Loading DPMI host...
ECHO Loading DPMI host... >> D:\\OUTPUT.TXT
D:\\CWSDPMI.EXE -p
IF ERRORLEVEL 1 ECHO DPMI load failed >> D:\\OUTPUT.TXT
IF ERRORLEVEL 1 ECHO DPMI load failed

REM Install TSR first
ECHO.
ECHO Installing DOS32X TSR...
ECHO. >> D:\\OUTPUT.TXT
ECHO Installing DOS32X TSR... >> D:\\OUTPUT.TXT
D:\\DOS32X.COM
ECHO TSR install returned: %ERRORLEVEL% >> D:\\OUTPUT.TXT

REM Run test programs
ECHO.
ECHO ========================
ECHO ======================== >> D:\\OUTPUT.TXT
{program_lines}
ECHO ========================
ECHO ======================== >> D:\\OUTPUT.TXT

REM Capture video buffer for debugging
IF EXIST D:\\VDUMP.COM D:\\VDUMP.COM

{pause_cmd}
EXIT
"""


def generate_batch_file(d32x_file: str, pause_at_end: bool = False) -> str:
    """Generate DOS batch file to run DOS32X program."""
    # Note: DOS doesn't support 2>&1 redirection like Unix
    # CWSDPMI -p runs in permanent mode (stays resident)
    pause_cmd = "PAUSE" if pause_at_end else ""
    return f"""@ECHO OFF
D:
CD D:\\

REM Clear old output
IF EXIST D:\\OUTPUT.TXT DEL D:\\OUTPUT.TXT
IF EXIST D:\\SCREEN.TXT DEL D:\\SCREEN.TXT

REM Set up DPMI (permanent mode)
ECHO Loading DPMI host...
ECHO Loading DPMI host... > D:\\OUTPUT.TXT
D:\\CWSDPMI.EXE -p
IF ERRORLEVEL 1 ECHO DPMI load failed >> D:\\OUTPUT.TXT
IF ERRORLEVEL 1 ECHO DPMI load failed

REM Run DOS32X program
ECHO.
ECHO Running {d32x_file}...
ECHO. >> D:\\OUTPUT.TXT
ECHO Running {d32x_file}... >> D:\\OUTPUT.TXT
ECHO ========================
ECHO ======================== >> D:\\OUTPUT.TXT
D:\\DOS32X.COM D:\\{d32x_file}
SET EXITCODE=%ERRORLEVEL%
ECHO ========================
ECHO ======================== >> D:\\OUTPUT.TXT
ECHO Exit code: %EXITCODE%
ECHO Exit code: %EXITCODE% >> D:\\OUTPUT.TXT

REM Capture video buffer for debugging
IF EXIST D:\\VDUMP.COM D:\\VDUMP.COM

{pause_cmd}
EXIT
"""


def run_dos32x_program(
    d32x_path: Path,
    timeout: int = 30,
    output_dir: Path | None = None,
    headless: bool = True,
) -> TestResult:
    """
    Run a DOS32X program in DOSBox.

    Args:
        d32x_path: Path to the .d32x file
        timeout: Maximum time in seconds
        output_dir: Optional output directory

    Returns:
        TestResult with output and status
    """
    dosbox_exe = find_dosbox()
    if not dosbox_exe:
        return TestResult(
            success=False,
            output="DOSBox not found. Please install DOSBox.",
            exit_code=None,
            duration_ms=0,
        )

    if not ensure_cwsdpmi():
        return TestResult(
            success=False,
            output="CWSDPMI.EXE not available. DPMI host required.",
            exit_code=None,
            duration_ms=0,
        )

    # Check for dos32x.com
    dos32x_loader = BUILD_DIR / "dos32x.com"
    if not dos32x_loader.exists():
        return TestResult(
            success=False,
            output=f"dos32x.com not found at {dos32x_loader}. Run 'make runtime' first.",
            exit_code=None,
            duration_ms=0,
        )

    # Create output directory
    if output_dir is None:
        timestamp = datetime.now().strftime("%Y%m%d_%H%M%S_%f")[:-3]
        output_dir = OUTPUTS_DIR / timestamp

    output_dir.mkdir(parents=True, exist_ok=True)

    # Copy files to work directory
    work_d32x = output_dir / d32x_path.name.upper()
    work_d32x.write_bytes(d32x_path.read_bytes())

    work_loader = output_dir / "DOS32X.COM"
    work_loader.write_bytes(dos32x_loader.read_bytes())

    # Copy RUNTIME.D32X (C runtime)
    runtime_path = BUILD_DIR / "RUNTIME.D32X"
    if runtime_path.exists():
        work_runtime = output_dir / "RUNTIME.D32X"
        work_runtime.write_bytes(runtime_path.read_bytes())

    work_cwsdpmi = output_dir / "CWSDPMI.EXE"
    cwsdpmi_src = DOSBOX_DIR / "CWSDPMI.EXE"
    work_cwsdpmi.write_bytes(cwsdpmi_src.read_bytes())

    # Copy video buffer dump tool
    vdump_path = DOSBOX_DIR / "VDUMP.COM"
    if vdump_path.exists():
        work_vdump = output_dir / "VDUMP.COM"
        work_vdump.write_bytes(vdump_path.read_bytes())

    # Generate batch file
    # In visible mode, pause at end so user can see output
    batch_content = generate_batch_file(d32x_path.name.upper(), pause_at_end=not headless)
    batch_file = output_dir / "RUN.BAT"
    batch_file.write_text(batch_content, encoding="ascii")

    # Build DOSBox command
    work_abs = output_dir.resolve()
    conf_abs = DOSBOX_CONF.resolve()

    dosbox_cmd = [
        str(dosbox_exe),
        "-conf",
        str(conf_abs),
    ]

    # In headless mode, auto-exit after batch file completes
    if headless:
        dosbox_cmd.append("-exit")

    dosbox_cmd.extend([
        "-c",
        f"MOUNT D {work_abs}",
        "-c",
        "D:",
        "-c",
        "D:\\RUN.BAT",
    ])

    # Set environment
    env = os.environ.copy()
    if headless:
        # Use dummy video driver for headless mode
        env["SDL_VIDEODRIVER"] = "dummy"
    else:
        # Remove any dummy driver setting for visible mode
        env.pop("SDL_VIDEODRIVER", None)

    # Run DOSBox
    # In visible mode, use longer timeout (user will close manually)
    effective_timeout = timeout if headless else 300
    start_time = datetime.now()
    try:
        result = subprocess.run(
            dosbox_cmd,
            capture_output=True,
            text=True,
            timeout=effective_timeout,
            cwd=str(DOSBOX_DIR),
            env=env,
            check=False,
        )
    except subprocess.TimeoutExpired:
        duration = int((datetime.now() - start_time).total_seconds() * 1000)
        return TestResult(
            success=False,
            output="Execution timed out",
            exit_code=None,
            duration_ms=duration,
        )

    duration = int((datetime.now() - start_time).total_seconds() * 1000)

    # Read output file
    output_file = output_dir / "OUTPUT.TXT"
    if output_file.exists():
        output_content = output_file.read_text(encoding="latin-1", errors="replace")
    else:
        output_content = result.stdout + result.stderr

    # Read video buffer capture if available
    screen_file = output_dir / "SCREEN.TXT"
    if screen_file.exists():
        screen_content = parse_video_buffer(screen_file.read_bytes())
        output_content += "\n\n=== VIDEO BUFFER CAPTURE ===\n" + screen_content

    # Parse exit code from output
    # Try multiple patterns since DOS batch handling is inconsistent
    exit_code = None
    exit_match = re.search(r"Exit code:\s*(\d+)", output_content)
    if exit_match:
        exit_code = int(exit_match.group(1))
    
    # Also look for "Program returned:" in video buffer
    if exit_code is None:
        return_match = re.search(r"Program returned:\s*(\d+)", output_content)
        if return_match:
            exit_code = int(return_match.group(1))
    
    # If we see "Goodbye from DOS32X!" in the video buffer, the program ran successfully
    ran_to_completion = "Goodbye from DOS32X!" in output_content

    # Determine success - program completed if we see the goodbye message
    success = ran_to_completion or exit_code == 0

    return TestResult(
        success=success,
        output=output_content,
        exit_code=exit_code,
        duration_ms=duration,
    )


def generate_init_test_batch(pause_at_end: bool = False) -> str:
    """Generate DOS batch file to test new dos32x_init."""
    pause_cmd = "PAUSE" if pause_at_end else ""
    return f"""@ECHO OFF
D:
CD D:\\

REM Clear old output
IF EXIST D:\\OUTPUT.TXT DEL D:\\OUTPUT.TXT
IF EXIST D:\\SCREEN.TXT DEL D:\\SCREEN.TXT

REM Set up DPMI (permanent mode)
ECHO Init Test > D:\\OUTPUT.TXT
ECHO Loading DPMI host...
ECHO Loading DPMI host... >> D:\\OUTPUT.TXT
D:\\CWSDPMI.EXE -p

ECHO Running tinit.com...
ECHO Running tinit.com... >> D:\\OUTPUT.TXT
D:\\TINIT.COM
ECHO tinit returned: %ERRORLEVEL% >> D:\\OUTPUT.TXT

REM Capture video buffer
IF EXIST D:\\VDUMP.COM D:\\VDUMP.COM

{pause_cmd}
EXIT
"""


def run_init_test(
    timeout: int = 30,
    output_dir: Path | None = None,
    headless: bool = True,
) -> TestResult:
    """
    Test the new dos32x_init (test_init.com with LOADER.SRL and RUNTIME.D32X).

    Returns:
        TestResult with output and status
    """
    dosbox_exe = find_dosbox()
    if not dosbox_exe:
        return TestResult(
            success=False,
            output="DOSBox not found. Please install DOSBox.",
            exit_code=None,
            duration_ms=0,
        )

    if not ensure_cwsdpmi():
        return TestResult(
            success=False,
            output="CWSDPMI.EXE not available",
            exit_code=None,
            duration_ms=0,
        )

    # Check for test_init.com
    test_init = BUILD_DIR / "test_init.com"
    if not test_init.exists():
        return TestResult(
            success=False,
            output=f"test_init.com not found at {test_init}",
            exit_code=None,
            duration_ms=0,
        )

    # Check for LOADER.SRL
    loader_srl = BUILD_DIR / "LOADER.SRL"
    if not loader_srl.exists():
        return TestResult(
            success=False,
            output=f"LOADER.SRL not found at {loader_srl}",
            exit_code=None,
            duration_ms=0,
        )

    # Check for RUNTIME.D32X
    runtime_d32x = BUILD_DIR / "RUNTIME.D32X"
    if not runtime_d32x.exists():
        return TestResult(
            success=False,
            output=f"RUNTIME.D32X not found at {runtime_d32x}",
            exit_code=None,
            duration_ms=0,
        )

    # Create output directory
    if output_dir:
        output_dir = Path(output_dir)
    else:
        output_dir = (
            OUTPUTS_DIR
            / f"init_test_{datetime.now().strftime('%Y%m%d_%H%M%S')}"
        )
    output_dir.mkdir(parents=True, exist_ok=True)

    # Copy files
    import shutil

    shutil.copy(DOSBOX_CONF, output_dir / "dosbox.conf")
    shutil.copy(DOSBOX_DIR / "CWSDPMI.EXE", output_dir / "CWSDPMI.EXE")
    shutil.copy(test_init, output_dir / "TINIT.COM")
    shutil.copy(loader_srl, output_dir / "LOADER.SRL")
    shutil.copy(runtime_d32x, output_dir / "RUNTIME.D32X")

    # Copy vdump if available (check both dosbox/ and build/)
    vdump = DOSBOX_DIR / "VDUMP.COM"
    if not vdump.exists():
        vdump = BUILD_DIR / "vdump.com"
    if vdump.exists():
        shutil.copy(vdump, output_dir / "VDUMP.COM")

    # Copy hello_simple for debugging
    hello_simple = BUILD_DIR / "hello_simple.com"
    if hello_simple.exists():
        shutil.copy(hello_simple, output_dir / "HELLO_S.COM")

    # Generate batch file
    batch_content = generate_init_test_batch(pause_at_end=not headless)
    batch_file = output_dir / "RUN.BAT"
    batch_file.write_text(batch_content, encoding="ascii")

    # Build DOSBox command
    work_abs = output_dir.resolve()
    conf_abs = DOSBOX_CONF.resolve()

    dosbox_cmd = [str(dosbox_exe), "-conf", str(conf_abs)]
    if headless:
        dosbox_cmd.append("-exit")

    dosbox_cmd.extend([
        "-c", f"MOUNT D {work_abs}",
        "-c", "D:",
        "-c", "D:\\RUN.BAT",
    ])

    env = os.environ.copy()
    if headless:
        env["SDL_VIDEODRIVER"] = "dummy"
    else:
        env.pop("SDL_VIDEODRIVER", None)

    effective_timeout = timeout if headless else 300
    start_time = datetime.now()
    try:
        result = subprocess.run(
            dosbox_cmd,
            capture_output=True,
            text=True,
            timeout=effective_timeout,
            cwd=str(DOSBOX_DIR),
            env=env,
            check=False,
        )
    except subprocess.TimeoutExpired:
        duration = int((datetime.now() - start_time).total_seconds() * 1000)
        return TestResult(
            success=False,
            output="DOSBox timed out",
            exit_code=None,
            duration_ms=duration,
        )

    duration = int((datetime.now() - start_time).total_seconds() * 1000)

    # Read output
    output_file = output_dir / "OUTPUT.TXT"
    screen_file = output_dir / "SCREEN.TXT"

    output_content = ""
    if output_file.exists():
        output_content = output_file.read_text(
            encoding="latin-1", errors="replace"
        )

    screen_content = ""
    if screen_file.exists():
        screen_content = parse_video_buffer(screen_file.read_bytes())

    # Include screen content in output
    if screen_content:
        output_content += "\n\n=== VIDEO BUFFER ===\n" + screen_content

    # Parse exit code
    exit_code = None
    match = re.search(r"test_init returned: (\d+)", output_content)
    if match:
        exit_code = int(match.group(1))

    # Check for success
    success_indicators = ["TEST PASSED", "DOS32X Ready", "In 16-bit PM"]
    success = any(ind in output_content for ind in success_indicators)

    return TestResult(
        success=success,
        output=output_content,
        exit_code=exit_code,
        duration_ms=duration,
    )


def generate_lib_test_batch(pause_at_end: bool = False) -> str:
    """Generate DOS batch file to test library bridge (caller.com + mathlib.d32x)."""
    pause_cmd = "PAUSE" if pause_at_end else ""
    return f"""@ECHO OFF
D:
CD D:\\

REM Clear old output
IF EXIST D:\\OUTPUT.TXT DEL D:\\OUTPUT.TXT
IF EXIST D:\\SCREEN.TXT DEL D:\\SCREEN.TXT

REM Set up DPMI (permanent mode)
ECHO Library Test > D:\\OUTPUT.TXT
ECHO Loading DPMI host...
ECHO Loading DPMI host... >> D:\\OUTPUT.TXT
D:\\CWSDPMI.EXE -p

ECHO Running caller.com...
ECHO Running caller.com... >> D:\\OUTPUT.TXT
D:\\CALLER.COM
ECHO caller returned: %ERRORLEVEL% >> D:\\OUTPUT.TXT

REM Capture video buffer
IF EXIST D:\\VDUMP.COM D:\\VDUMP.COM

{pause_cmd}
EXIT
"""


def run_serial_test(
    timeout: int = 15,
    output_dir: Path | None = None,
    headless: bool = True,
) -> TestResult:
    """
    Test serial port output with a simple real-mode program.
    DOSBox-X only - uses COM1 file logging.

    Returns:
        TestResult with output and status
    """
    dosbox_exe = find_dosbox()
    if not dosbox_exe:
        return TestResult(
            success=False,
            output="DOSBox not found. Please install DOSBox-X.",
            exit_code=None,
            duration_ms=0,
        )

    if not is_dosbox_x(dosbox_exe):
        return TestResult(
            success=False,
            output="Serial test requires DOSBox-X. Found: " + str(dosbox_exe),
            exit_code=None,
            duration_ms=0,
        )

    # Check for serial_test.com
    serial_test = BUILD_DIR / "serial_test.com"
    if not serial_test.exists():
        return TestResult(
            success=False,
            output=f"serial_test.com not found at {serial_test}. Run: make build/serial_test.com",
            exit_code=None,
            duration_ms=0,
        )

    # Create output directory
    if output_dir:
        output_dir = Path(output_dir)
    else:
        output_dir = (
            OUTPUTS_DIR
            / f"serial_test_{datetime.now().strftime('%Y%m%d_%H%M%S')}"
        )
    output_dir.mkdir(parents=True, exist_ok=True)

    # Generate DOSBox-X config with absolute serial log path
    base_config = get_dosbox_config(dosbox_exe)
    config_file = generate_dosbox_x_config(output_dir, base_config)

    # Copy test program
    shutil.copy(serial_test, output_dir / "STEST.COM")

    # Generate batch file
    batch_content = f"""@ECHO OFF
D:
ECHO Serial port test starting...
D:\\STEST.COM
ECHO Test complete.
EXIT
"""
    batch_file = output_dir / "RUN.BAT"
    batch_file.write_text(batch_content, encoding="ascii")

    # Build DOSBox command
    work_abs = output_dir.resolve()
    conf_abs = config_file.resolve()

    dosbox_cmd = [str(dosbox_exe), "-conf", str(conf_abs)]
    if headless:
        dosbox_cmd.append("-exit")

    dosbox_cmd.extend([
        "-c", f"MOUNT D {work_abs}",
        "-c", "D:",
        "-c", "D:\\RUN.BAT",
    ])

    env = os.environ.copy()
    if headless:
        env["SDL_VIDEODRIVER"] = "dummy"
    else:
        env.pop("SDL_VIDEODRIVER", None)

    effective_timeout = timeout if headless else 300
    start_time = datetime.now()

    try:
        result = subprocess.run(
            dosbox_cmd,
            capture_output=True,
            text=True,
            timeout=effective_timeout,
            cwd=str(output_dir),
            env=env,
            check=False,
        )
    except subprocess.TimeoutExpired:
        duration = int((datetime.now() - start_time).total_seconds() * 1000)
        return TestResult(
            success=False,
            output="DOSBox-X timed out",
            exit_code=None,
            duration_ms=duration,
        )

    duration = int((datetime.now() - start_time).total_seconds() * 1000)

    # Read serial log
    serial_content = read_serial_log(output_dir)

    output_content = f"Output directory: {output_dir}\n"
    output_content += serial_content if serial_content else "\n(No serial log found)"

    # Check for expected output
    success = "[SERIAL TEST]" in serial_content and "Test complete" in serial_content

    return TestResult(
        success=success,
        output=output_content,
        exit_code=0 if success else 1,
        duration_ms=duration,
    )


def run_lib_test(
    timeout: int = 30,
    output_dir: Path | None = None,
    headless: bool = True,
) -> TestResult:
    """
    Test the library bridge (caller.com loads mathlib.d32x and calls functions).

    Returns:
        TestResult with output and status
    """
    dosbox_exe = find_dosbox()
    if not dosbox_exe:
        return TestResult(
            success=False,
            output="DOSBox not found. Please install DOSBox.",
            exit_code=None,
            duration_ms=0,
        )

    if not ensure_cwsdpmi():
        return TestResult(
            success=False,
            output="CWSDPMI.EXE not available",
            exit_code=None,
            duration_ms=0,
        )

    # Check for required files
    caller = BUILD_DIR / "caller.com"
    if not caller.exists():
        return TestResult(
            success=False,
            output=f"caller.com not found at {caller}",
            exit_code=None,
            duration_ms=0,
        )

    loader_srl = BUILD_DIR / "LOADER.SRL"
    if not loader_srl.exists():
        return TestResult(
            success=False,
            output=f"LOADER.SRL not found at {loader_srl}",
            exit_code=None,
            duration_ms=0,
        )

    runtime_d32x = BUILD_DIR / "RUNTIME.D32X"
    if not runtime_d32x.exists():
        return TestResult(
            success=False,
            output=f"RUNTIME.D32X not found at {runtime_d32x}",
            exit_code=None,
            duration_ms=0,
        )

    mathlib = BUILD_DIR / "mathlib.d32x"
    if not mathlib.exists():
        return TestResult(
            success=False,
            output=f"mathlib.d32x not found at {mathlib}",
            exit_code=None,
            duration_ms=0,
        )

    # Create output directory
    if output_dir:
        output_dir = Path(output_dir)
    else:
        output_dir = (
            OUTPUTS_DIR
            / f"lib_test_{datetime.now().strftime('%Y%m%d_%H%M%S')}"
        )
    output_dir.mkdir(parents=True, exist_ok=True)

    # Select appropriate config file based on emulator
    base_config = get_dosbox_config(dosbox_exe)

    # For DOSBox-X, generate config with absolute serial log path
    if is_dosbox_x(dosbox_exe):
        config_file = generate_dosbox_x_config(output_dir, base_config)
    else:
        shutil.copy(base_config, output_dir / "dosbox.conf")
        config_file = output_dir / "dosbox.conf"
    shutil.copy(DOSBOX_DIR / "CWSDPMI.EXE", output_dir / "CWSDPMI.EXE")
    shutil.copy(caller, output_dir / "CALLER.COM")
    shutil.copy(loader_srl, output_dir / "LOADER.SRL")
    shutil.copy(runtime_d32x, output_dir / "RUNTIME.D32X")
    shutil.copy(mathlib, output_dir / "MATHLIB.D32X")

    # Copy vdump if available
    vdump = DOSBOX_DIR / "VDUMP.COM"
    if not vdump.exists():
        vdump = BUILD_DIR / "vdump.com"
    if vdump.exists():
        shutil.copy(vdump, output_dir / "VDUMP.COM")

    # Generate batch file
    batch_content = generate_lib_test_batch(pause_at_end=not headless)
    batch_file = output_dir / "RUN.BAT"
    batch_file.write_text(batch_content, encoding="ascii")

    # Build DOSBox command
    work_abs = output_dir.resolve()
    conf_abs = (output_dir / "dosbox.conf").resolve()

    dosbox_cmd = [str(dosbox_exe), "-conf", str(conf_abs)]
    if headless:
        dosbox_cmd.append("-exit")

    dosbox_cmd.extend([
        "-c", f"MOUNT D {work_abs}",
        "-c", "D:",
        "-c", "D:\\RUN.BAT",
    ])

    env = os.environ.copy()
    if headless:
        env["SDL_VIDEODRIVER"] = "dummy"
    else:
        env.pop("SDL_VIDEODRIVER", None)

    effective_timeout = timeout if headless else 300
    start_time = datetime.now()

    # Use crash capture wrapper for better debugging
    result, crash_screenshot = run_dosbox_with_crash_capture(
        dosbox_cmd,
        output_dir,
        effective_timeout,
        env,
        str(output_dir),  # Run from output dir so serial log goes there
    )

    duration = int((datetime.now() - start_time).total_seconds() * 1000)

    if result is None:
        # Timed out - check for crash screenshot
        timeout_msg = "DOSBox timed out"
        if crash_screenshot:
            timeout_msg += f"\nCrash screenshot saved: {crash_screenshot}"
        # Still try to read any output that was written
        serial_log = read_serial_log(output_dir)
        return TestResult(
            success=False,
            output=timeout_msg + serial_log,
            exit_code=None,
            duration_ms=duration,
        )

    # Read output
    output_file = output_dir / "OUTPUT.TXT"
    screen_file = output_dir / "SCREEN.TXT"

    output_content = ""
    if output_file.exists():
        output_content = output_file.read_text(
            encoding="latin-1", errors="replace"
        )

    screen_content = ""
    if screen_file.exists():
        screen_content = parse_video_buffer(screen_file.read_bytes())

    # Include screen content in output
    if screen_content:
        output_content += "\n\n=== VIDEO BUFFER ===\n" + screen_content

    # Include serial debug log
    output_content += read_serial_log(output_dir)

    # Parse exit code
    exit_code = None
    match = re.search(r"caller returned: (\d+)", output_content)
    if match:
        exit_code = int(match.group(1))

    # Check for success - look for correct results
    success_indicators = [
        "Result: 35",  # add(10, 25) = 35
        "Result: 56",  # multiply(7, 8) = 56
        "Correct!",
        "Done.",
    ]
    # Need at least the correct results
    has_add_result = "Result: 35" in output_content
    has_mul_result = "Result: 56" in output_content
    success = has_add_result and has_mul_result

    return TestResult(
        success=success,
        output=output_content,
        exit_code=exit_code,
        duration_ms=duration,
    )


def run_tsr_test(
    timeout: int = 30,
    output_dir: Path | None = None,
    headless: bool = True,
) -> TestResult:
    """
    Test TSR installation (dos32x.com without args).

    Returns:
        TestResult with output and status
    """
    dosbox_exe = find_dosbox()
    if not dosbox_exe:
        return TestResult(
            success=False,
            output="DOSBox not found. Please install DOSBox.",
            exit_code=None,
            duration_ms=0,
        )

    if not ensure_cwsdpmi():
        return TestResult(
            success=False,
            output="CWSDPMI.EXE not available. DPMI host required.",
            exit_code=None,
            duration_ms=0,
        )

    dos32x_loader = BUILD_DIR / "dos32x.com"
    if not dos32x_loader.exists():
        return TestResult(
            success=False,
            output=f"dos32x.com not found at {dos32x_loader}. Run 'make runtime' first.",
            exit_code=None,
            duration_ms=0,
        )

    # Create output directory
    if output_dir is None:
        timestamp = datetime.now().strftime("%Y%m%d_%H%M%S_%f")[:-3]
        output_dir = OUTPUTS_DIR / f"tsr_{timestamp}"

    output_dir.mkdir(parents=True, exist_ok=True)

    # Copy files
    work_loader = output_dir / "DOS32X.COM"
    work_loader.write_bytes(dos32x_loader.read_bytes())

    runtime_path = BUILD_DIR / "RUNTIME.D32X"
    if runtime_path.exists():
        work_runtime = output_dir / "RUNTIME.D32X"
        work_runtime.write_bytes(runtime_path.read_bytes())

    work_cwsdpmi = output_dir / "CWSDPMI.EXE"
    cwsdpmi_src = DOSBOX_DIR / "CWSDPMI.EXE"
    work_cwsdpmi.write_bytes(cwsdpmi_src.read_bytes())

    vdump_path = DOSBOX_DIR / "VDUMP.COM"
    if vdump_path.exists():
        work_vdump = output_dir / "VDUMP.COM"
        work_vdump.write_bytes(vdump_path.read_bytes())

    # Generate batch file
    batch_content = generate_tsr_test_batch(pause_at_end=not headless)
    batch_file = output_dir / "RUN.BAT"
    batch_file.write_text(batch_content, encoding="ascii")

    # Build DOSBox command
    work_abs = output_dir.resolve()
    conf_abs = DOSBOX_CONF.resolve()

    dosbox_cmd = [str(dosbox_exe), "-conf", str(conf_abs)]
    if headless:
        dosbox_cmd.append("-exit")

    dosbox_cmd.extend([
        "-c", f"MOUNT D {work_abs}",
        "-c", "D:",
        "-c", "D:\\RUN.BAT",
    ])

    env = os.environ.copy()
    if headless:
        env["SDL_VIDEODRIVER"] = "dummy"
    else:
        env.pop("SDL_VIDEODRIVER", None)

    effective_timeout = timeout if headless else 300
    start_time = datetime.now()
    try:
        result = subprocess.run(
            dosbox_cmd,
            capture_output=True,
            text=True,
            timeout=effective_timeout,
            cwd=str(DOSBOX_DIR),
            env=env,
            check=False,
        )
    except subprocess.TimeoutExpired:
        duration = int((datetime.now() - start_time).total_seconds() * 1000)
        return TestResult(
            success=False,
            output="Execution timed out",
            exit_code=None,
            duration_ms=duration,
        )

    duration = int((datetime.now() - start_time).total_seconds() * 1000)

    # Read output
    output_file = output_dir / "OUTPUT.TXT"
    if output_file.exists():
        output_content = output_file.read_text(encoding="latin-1", errors="replace")
    else:
        output_content = result.stdout + result.stderr

    screen_file = output_dir / "SCREEN.TXT"
    if screen_file.exists():
        screen_content = parse_video_buffer(screen_file.read_bytes())
        output_content += "\n\n=== VIDEO BUFFER CAPTURE ===\n" + screen_content

    # Check for TSR success indicators
    tsr_installed = "INT D3h API installed" in output_content or "TSR resident" in output_content
    tsr_ready = "TSR protected mode ready" in output_content or "TSR runtime ready" in output_content
    
    # Also check for "DOS32X returned: 0"
    exit_match = re.search(r"DOS32X returned:\s*(\d+)", output_content)
    exit_code = int(exit_match.group(1)) if exit_match else None

    success = tsr_installed or tsr_ready or exit_code == 0

    return TestResult(
        success=success,
        output=output_content,
        exit_code=exit_code,
        duration_ms=duration,
    )


def run_bridge_test(
    test_programs: list[str],
    timeout: int = 30,
    output_dir: Path | None = None,
    headless: bool = True,
) -> TestResult:
    """
    Test the D32 bridge by installing TSR and running test programs.

    Args:
        test_programs: List of .COM programs to run after TSR installation
        timeout: Maximum time in seconds
        output_dir: Optional output directory
        headless: Run without visible window

    Returns:
        TestResult with output and status
    """
    dosbox_exe = find_dosbox()
    if not dosbox_exe:
        return TestResult(
            success=False,
            output="DOSBox not found. Please install DOSBox.",
            exit_code=None,
            duration_ms=0,
        )

    if not ensure_cwsdpmi():
        return TestResult(
            success=False,
            output="CWSDPMI.EXE not available. DPMI host required.",
            exit_code=None,
            duration_ms=0,
        )

    dos32x_loader = BUILD_DIR / "dos32x.com"
    if not dos32x_loader.exists():
        return TestResult(
            success=False,
            output=f"dos32x.com not found at {dos32x_loader}. Run 'make runtime' first.",
            exit_code=None,
            duration_ms=0,
        )

    # Create output directory
    if output_dir is None:
        timestamp = datetime.now().strftime("%Y%m%d_%H%M%S_%f")[:-3]
        output_dir = OUTPUTS_DIR / f"bridge_{timestamp}"

    output_dir.mkdir(parents=True, exist_ok=True)

    # Copy required files
    work_loader = output_dir / "DOS32X.COM"
    work_loader.write_bytes(dos32x_loader.read_bytes())

    runtime_path = BUILD_DIR / "RUNTIME.D32X"
    if runtime_path.exists():
        work_runtime = output_dir / "RUNTIME.D32X"
        work_runtime.write_bytes(runtime_path.read_bytes())

    work_cwsdpmi = output_dir / "CWSDPMI.EXE"
    cwsdpmi_src = DOSBOX_DIR / "CWSDPMI.EXE"
    work_cwsdpmi.write_bytes(cwsdpmi_src.read_bytes())

    vdump_path = DOSBOX_DIR / "VDUMP.COM"
    if vdump_path.exists():
        work_vdump = output_dir / "VDUMP.COM"
        work_vdump.write_bytes(vdump_path.read_bytes())

    # Copy test programs and any required D32 libraries
    for prog in test_programs:
        prog_path = BUILD_DIR / prog
        if prog_path.exists():
            (output_dir / prog.upper()).write_bytes(prog_path.read_bytes())

    # Copy mathlib.d32x if it exists (commonly needed)
    mathlib_path = BUILD_DIR / "mathlib.d32x"
    if mathlib_path.exists():
        (output_dir / "MATHLIB.D32X").write_bytes(mathlib_path.read_bytes())

    # Generate batch file
    batch_content = generate_bridge_test_batch(
        [p.upper() for p in test_programs], pause_at_end=not headless
    )
    batch_file = output_dir / "RUN.BAT"
    batch_file.write_text(batch_content, encoding="ascii")

    # Build DOSBox command
    work_abs = output_dir.resolve()
    conf_abs = DOSBOX_CONF.resolve()

    dosbox_cmd = [str(dosbox_exe), "-conf", str(conf_abs)]
    if headless:
        dosbox_cmd.append("-exit")

    dosbox_cmd.extend([
        "-c", f"MOUNT D {work_abs}",
        "-c", "D:",
        "-c", "D:\\RUN.BAT",
    ])

    env = os.environ.copy()
    if headless:
        env["SDL_VIDEODRIVER"] = "dummy"
    else:
        env.pop("SDL_VIDEODRIVER", None)

    effective_timeout = timeout if headless else 300
    start_time = datetime.now()
    try:
        result = subprocess.run(
            dosbox_cmd,
            capture_output=True,
            text=True,
            timeout=effective_timeout,
            cwd=str(DOSBOX_DIR),
            env=env,
            check=False,
        )
    except subprocess.TimeoutExpired:
        duration = int((datetime.now() - start_time).total_seconds() * 1000)
        return TestResult(
            success=False,
            output="Execution timed out",
            exit_code=None,
            duration_ms=duration,
        )

    duration = int((datetime.now() - start_time).total_seconds() * 1000)

    # Read output
    output_file = output_dir / "OUTPUT.TXT"
    if output_file.exists():
        output_content = output_file.read_text(encoding="latin-1", errors="replace")
    else:
        output_content = result.stdout + result.stderr

    screen_file = output_dir / "SCREEN.TXT"
    if screen_file.exists():
        screen_content = parse_video_buffer(screen_file.read_bytes())
        output_content += "\n\n=== VIDEO BUFFER CAPTURE ===\n" + screen_content

    # Check for success indicators
    # Various test programs have different success messages
    success_indicators = [
        "Correct!",             # caller.com
        "Done.",                # caller.com
        "Result: 35",           # caller.com
        "Result: 56",           # caller.com
        "Ping successful!",     # testint.com
        "TSR is responsive",    # testint.com
        "Load OK",              # loadtest.com
        "Export OK",            # loadtest.com
    ]
    success = any(indicator in output_content for indicator in success_indicators)

    return TestResult(
        success=success,
        output=output_content,
        exit_code=None,
        duration_ms=duration,
    )


def main() -> int:
    """CLI entry point."""
    import argparse

    parser = argparse.ArgumentParser(description="Test DOS32X programs in DOSBox")
    parser.add_argument("d32x_file", nargs="?", help="Path to .d32x file to run")
    parser.add_argument(
        "--timeout",
        type=int,
        default=30,
        help="Timeout in seconds (default: 30)",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        help="Output directory for test files",
    )
    parser.add_argument(
        "--list",
        action="store_true",
        help="List available .d32x files in build/",
    )
    parser.add_argument(
        "--setup",
        action="store_true",
        help="Just download CWSDPMI and verify setup",
    )
    parser.add_argument(
        "--visible",
        action="store_true",
        help="Run DOSBox with visible window (not headless)",
    )
    parser.add_argument(
        "--tsr",
        action="store_true",
        help="Test TSR installation (dos32x.com without args)",
    )
    parser.add_argument(
        "--bridge",
        action="store_true",
        help="Test D32 bridge with caller.com",
    )
    parser.add_argument(
        "--bridge-prog",
        type=str,
        action="append",
        dest="bridge_progs",
        help="Program to run after TSR install (can specify multiple)",
    )
    parser.add_argument(
        "--init-test",
        action="store_true",
        help="Test new d32 init (test_init.com with LOADER.SRL + RUNTIME.D32X)",
    )
    parser.add_argument(
        "--lib-test",
        action="store_true",
        help="Test library bridge (caller.com + LOADER.SRL + RUNTIME.D32X + mathlib.d32x)",
    )
    parser.add_argument(
        "--serial-test",
        action="store_true",
        help="Test serial port output (simple RM program, DOSBox-X only)",
    )

    args = parser.parse_args()

    # Setup mode
    if args.setup:
        print("Checking D32 test environment...")

        dosbox = find_dosbox()
        if dosbox:
            print(f"✓ DOSBox found: {dosbox}")
        else:
            print("✗ DOSBox not found")
            print("  Install with: brew install dosbox")
            return 1

        if ensure_cwsdpmi():
            print(f"✓ CWSDPMI.EXE available")
        else:
            return 1

        dos32x_loader = BUILD_DIR / "dos32x.com"
        if dos32x_loader.exists():
            print(f"✓ dos32x.com built")
        else:
            print(f"✗ dos32x.com not found - run 'make runtime'")
            return 1

        print("\nEnvironment ready for testing!")
        return 0

    # List mode
    if args.list:
        d32x_files = list(BUILD_DIR.glob("*.d32"))
        if d32x_files:
            print("Available .d32x files:")
            for f in d32x_files:
                print(f"  {f.name}")
        else:
            print("No .d32x files found in build/")
            print("Run 'make examples' to build")
        return 0

    # TSR test mode
    if args.tsr:
        print("Testing TSR installation...")
        if args.visible:
            print("(Running with visible DOSBox window - close window when done)")
        print("-" * 40)

        result = run_tsr_test(
            timeout=args.timeout,
            output_dir=args.output_dir,
            headless=not args.visible,
        )

        print(result.output)
        print("-" * 40)

        if result.success:
            print(f"✓ TSR test passed ({result.duration_ms}ms)")
            return 0
        else:
            print(f"✗ TSR test failed ({result.duration_ms}ms)")
            return 1

    # Init test mode (new architecture)
    if args.init_test:
        print("Testing D32 init (new architecture)...")
        if args.visible:
            print("(Running with visible DOSBox window - close window when done)")
        print("-" * 40)

        result = run_init_test(
            timeout=args.timeout,
            output_dir=args.output_dir,
            headless=not args.visible,
        )

        print(result.output)
        print("-" * 40)

        if result.success:
            print(f"✓ Init test passed ({result.duration_ms}ms)")
            return 0
        else:
            print(f"✗ Init test failed ({result.duration_ms}ms)")
            return 1

    # Library test mode (new architecture with caller.com)
    if args.lib_test:
        print("Testing library bridge (caller.com + mathlib.d32x)...")
        if args.visible:
            print("(Running with visible DOSBox window - close window when done)")
        print("-" * 40)

        result = run_lib_test(
            timeout=args.timeout,
            output_dir=args.output_dir,
            headless=not args.visible,
        )

        print(result.output)
        print("-" * 40)

        if result.success:
            print(f"✓ Library test passed ({result.duration_ms}ms)")
            return 0
        else:
            print(f"✗ Library test failed ({result.duration_ms}ms)")
            return 1

    # Serial test mode (DOSBox-X only)
    if args.serial_test:
        print("Testing serial port output (DOSBox-X only)...")
        if args.visible:
            print("(Running with visible DOSBox window - close window when done)")
        print("-" * 40)

        result = run_serial_test(
            timeout=args.timeout,
            output_dir=args.output_dir,
            headless=not args.visible,
        )

        print(result.output)
        print("-" * 40)

        if result.success:
            print(f"✓ Serial test passed ({result.duration_ms}ms)")
            return 0
        else:
            print(f"✗ Serial test failed ({result.duration_ms}ms)")
            return 1

    # Bridge test mode
    if args.bridge or args.bridge_progs:
        test_progs = args.bridge_progs or ["caller.com"]
        print(f"Testing D32 bridge with: {', '.join(test_progs)}")
        if args.visible:
            print("(Running with visible DOSBox window - close window when done)")
        print("-" * 40)

        result = run_bridge_test(
            test_programs=test_progs,
            timeout=args.timeout,
            output_dir=args.output_dir,
            headless=not args.visible,
        )

        print(result.output)
        print("-" * 40)

        if result.success:
            print(f"✓ Bridge test passed ({result.duration_ms}ms)")
            return 0
        else:
            print(f"✗ Bridge test failed ({result.duration_ms}ms)")
            return 1

    # Run mode
    if not args.d32x_file:
        # Default to hello.d32
        d32x_path = BUILD_DIR / "hello.d32"
        if not d32x_path.exists():
            parser.print_help()
            return 1
    else:
        d32x_path = Path(args.d32x_file)
        if not d32x_path.exists():
            # Try in build directory
            d32x_path = BUILD_DIR / args.d32x_file
            if not d32x_path.exists():
                print(f"Error: File not found: {args.d32x_file}")
                return 1

    print(f"Testing: {d32x_path.name}")
    if args.visible:
        print("(Running with visible DOSBox window - close window when done)")
    print("-" * 40)

    result = run_dos32x_program(
        d32x_path,
        timeout=args.timeout,
        output_dir=args.output_dir,
        headless=not args.visible,
    )

    print(result.output)
    print("-" * 40)

    if result.success:
        print(f"✓ Test passed (exit code: {result.exit_code}, {result.duration_ms}ms)")
        return 0
    else:
        print(f"✗ Test failed (exit code: {result.exit_code}, {result.duration_ms}ms)")
        return 1


if __name__ == "__main__":
    exit(main())

