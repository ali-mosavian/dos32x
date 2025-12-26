#!/usr/bin/env python3
"""Test D32 programs in DOSBox with DPMI support."""

from __future__ import annotations

import os
import re
import subprocess
from typing import TYPE_CHECKING
from pathlib import Path
from datetime import datetime
from dataclasses import dataclass

if TYPE_CHECKING:
    pass

# DOSBox executable path (macOS)
DOSBOX_PATH = Path("/Applications/dosbox.app/Contents/MacOS/DOSBox")

# Alternative paths to check
DOSBOX_ALTERNATIVES = [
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
    """Result of running a D32 program."""

    success: bool
    output: str
    exit_code: int | None
    duration_ms: int


def generate_batch_file(d32_file: str, pause_at_end: bool = False) -> str:
    """Generate DOS batch file to run D32 program."""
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

REM Run D32 program
ECHO.
ECHO Running {d32_file}...
ECHO. >> D:\\OUTPUT.TXT
ECHO Running {d32_file}... >> D:\\OUTPUT.TXT
ECHO ========================
ECHO ======================== >> D:\\OUTPUT.TXT
D:\\D32LOAD.COM D:\\{d32_file}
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


def run_d32_program(
    d32_path: Path,
    timeout: int = 30,
    output_dir: Path | None = None,
    headless: bool = True,
) -> TestResult:
    """
    Run a D32 program in DOSBox.

    Args:
        d32_path: Path to the .d32 file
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

    # Check for d32load.com
    d32load = BUILD_DIR / "d32load.com"
    if not d32load.exists():
        return TestResult(
            success=False,
            output=f"d32load.com not found at {d32load}. Run 'make runtime' first.",
            exit_code=None,
            duration_ms=0,
        )

    # Create output directory
    if output_dir is None:
        timestamp = datetime.now().strftime("%Y%m%d_%H%M%S_%f")[:-3]
        output_dir = OUTPUTS_DIR / timestamp

    output_dir.mkdir(parents=True, exist_ok=True)

    # Copy files to work directory
    work_d32 = output_dir / d32_path.name.upper()
    work_d32.write_bytes(d32_path.read_bytes())

    work_loader = output_dir / "D32LOAD.COM"
    work_loader.write_bytes(d32load.read_bytes())

    # Copy RUNTIME.D32 (C runtime)
    runtime_path = BUILD_DIR / "RUNTIME.D32"
    if runtime_path.exists():
        work_runtime = output_dir / "RUNTIME.D32"
        work_runtime.write_bytes(runtime_path.read_bytes())

    work_cwsdpmi = output_dir / "CWSDPMI.EXE"
    cwsdpmi_src = DOSBOX_DIR / "CWSDPMI.EXE"
    work_cwsdpmi.write_bytes(cwsdpmi_src.read_bytes())

    # Copy video buffer dump tool
    vdump_path = BUILD_DIR / "vdump.com"
    if vdump_path.exists():
        work_vdump = output_dir / "VDUMP.COM"
        work_vdump.write_bytes(vdump_path.read_bytes())

    # Generate batch file
    # In visible mode, pause at end so user can see output
    batch_content = generate_batch_file(d32_path.name.upper(), pause_at_end=not headless)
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
        screen_content = screen_file.read_text(encoding="latin-1", errors="replace")
        output_content += "\n\n=== VIDEO BUFFER CAPTURE ===\n" + screen_content

    # Parse exit code from output
    exit_code = None
    exit_match = re.search(r"Exit code:\s*(\d+)", output_content)
    if exit_match:
        exit_code = int(exit_match.group(1))

    # Determine success
    success = exit_code == 0 if exit_code is not None else False

    return TestResult(
        success=success,
        output=output_content,
        exit_code=exit_code,
        duration_ms=duration,
    )


def main() -> int:
    """CLI entry point."""
    import argparse

    parser = argparse.ArgumentParser(description="Test D32 programs in DOSBox")
    parser.add_argument("d32_file", nargs="?", help="Path to .d32 file to run")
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
        help="List available .d32 files in build/",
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

        d32load = BUILD_DIR / "d32load.com"
        if d32load.exists():
            print(f"✓ d32load.com built")
        else:
            print(f"✗ d32load.com not found - run 'make runtime'")
            return 1

        print("\nEnvironment ready for testing!")
        return 0

    # List mode
    if args.list:
        d32_files = list(BUILD_DIR.glob("*.d32"))
        if d32_files:
            print("Available .d32 files:")
            for f in d32_files:
                print(f"  {f.name}")
        else:
            print("No .d32 files found in build/")
            print("Run 'make examples' to build")
        return 0

    # Run mode
    if not args.d32_file:
        # Default to hello.d32
        d32_path = BUILD_DIR / "hello.d32"
        if not d32_path.exists():
            parser.print_help()
            return 1
    else:
        d32_path = Path(args.d32_file)
        if not d32_path.exists():
            # Try in build directory
            d32_path = BUILD_DIR / args.d32_file
            if not d32_path.exists():
                print(f"Error: File not found: {args.d32_file}")
                return 1

    print(f"Testing: {d32_path.name}")
    if args.visible:
        print("(Running with visible DOSBox window - close window when done)")
    print("-" * 40)

    result = run_d32_program(
        d32_path,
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

