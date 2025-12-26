# DOSBox-X Debugging for D32 Tests

This document describes approaches for debugging D32 tests when DOSBox-X crashes or hangs.

## Problem

When DOSBox-X hangs or crashes during automated testing:
- The `VDUMP.COM` screen capture never runs (it's at the end of the batch file)
- Headless mode (`SDL_VIDEODRIVER=dummy`) has no visible output
- Force-quit often doesn't work (processes get stuck in uninterruptible sleep)
- We have no way to see what was on screen when the crash occurred

## Solution 1: Host-Side Screen Capture on Timeout

Capture the DOSBox-X window from macOS **before** killing the hung process.

### Implementation

Modify `dosbox/test.py` to:

1. **Run in visible mode** (not headless) when debugging crashes
2. **Use `Popen` instead of `subprocess.run`** for finer control
3. **Capture screenshot before killing** on timeout

```python
import subprocess
import time
from pathlib import Path


def capture_dosbox_window(output_dir: Path) -> Path | None:
    """Capture DOSBox-X window screenshot using macOS screencapture.
    
    Returns path to screenshot if successful, None otherwise.
    """
    screenshot_path = output_dir / "crash_screenshot.png"
    
    try:
        # Capture entire screen (simple, reliable)
        # -x = no sound, -t png = PNG format
        result = subprocess.run(
            ["screencapture", "-x", "-t", "png", str(screenshot_path)],
            capture_output=True,
            timeout=5,
        )
        
        if screenshot_path.exists() and screenshot_path.stat().st_size > 0:
            return screenshot_path
            
    except Exception as e:
        print(f"Screenshot capture failed: {e}")
    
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
```

### Usage in Test Functions

Replace the `subprocess.run` call in test functions:

```python
# OLD:
try:
    result = subprocess.run(dosbox_cmd, ...)
except subprocess.TimeoutExpired:
    return TestResult(success=False, output="Timeout", ...)

# NEW:
result, screenshot = run_dosbox_with_crash_capture(
    dosbox_cmd, output_dir, timeout, env, cwd
)

if result is None:
    # Timed out - check for screenshot
    output = "DOSBox-X timed out - crashed or hung"
    if screenshot:
        output += f"\n\nCrash screenshot saved: {screenshot}"
    return TestResult(success=False, output=output, ...)
```

### Limitations

- Only works in **visible mode** (not headless)
- Captures entire screen, not just DOSBox window
- Requires macOS `screencapture` command

---

## Solution 2: DOSBox-X Serial Port Logging

DOSBox-X can redirect serial port output to a file. Configure the emulator to log COM1 to a file, then write debug output to COM1 from your DOS program.

### Configuration

In `dosbox/dosbox-x.conf`:

```ini
[serial]
serial1=file:serial_debug.log
```

This creates `serial_debug.log` in the DOSBox-X working directory.

### Runtime Debug Output

Add a simple serial output function to your runtime:

```c
// COM1 ports
#define COM1_DATA    0x3F8
#define COM1_STATUS  0x3FD

// Wait for transmitter to be ready, then send byte
static void serial_putchar(char c) {
    // Wait for transmitter holding register empty (bit 5)
    while ((inportb(COM1_STATUS) & 0x20) == 0)
        ;
    outportb(COM1_DATA, c);
}

void debug_serial(const char* msg) {
    while (*msg) {
        if (*msg == '\n')
            serial_putchar('\r');  // Add CR before LF
        serial_putchar(*msg++);
    }
}

void debug_serial_hex(uint32_t value) {
    static const char hex[] = "0123456789ABCDEF";
    char buf[11] = "0x00000000";
    for (int i = 9; i >= 2; i--) {
        buf[i] = hex[value & 0xF];
        value >>= 4;
    }
    debug_serial(buf);
}
```

### Assembly Version (for d32lib.asm)

```nasm
; Serial debug output - write string to COM1
; Input: DS:SI = null-terminated string
serial_debug:
    push ax
    push dx
    push si
.loop:
    lodsb
    test al, al
    jz .done
    
    ; Wait for transmitter ready
    mov dx, 0x3FD        ; COM1 line status register
.wait:
    in al, dx
    test al, 0x20        ; Transmitter holding register empty?
    jz .wait
    
    ; Send character
    mov dx, 0x3F8        ; COM1 data register
    mov al, [si-1]       ; Get character again
    out dx, al
    jmp .loop
    
.done:
    pop si
    pop dx
    pop ax
    ret
```

### Benefits

- Works in **headless mode**
- Provides **real-time** debug output (not just final state)
- Can trace execution path through crashes
- Output survives crashes (written to file as it happens)

### Test Script Changes

Read the serial log after DOSBox exits:

```python
# After DOSBox completes (or times out)
serial_log = output_dir / "serial_debug.log"
if serial_log.exists():
    serial_content = serial_log.read_text(encoding="latin-1", errors="replace")
    output_content += "\n\n=== SERIAL DEBUG LOG ===\n" + serial_content
```

---

## Solution 3: DOSBox-X Specific Features

DOSBox-X has additional debugging features not in vanilla DOSBox.

### Debugger Mode

DOSBox-X has a built-in debugger. Start with:

```bash
dosbox-x -debug
```

Or enable in config:

```ini
[sdl]
showdetails=true

[dosbox]
# Enable debugger
startmapper=false
```

### Logging

DOSBox-X can log various subsystems:

```ini
[log]
logfile=dosbox-x.log
vga=true
cpu=false
int21=true
```

### Auto-Save State

DOSBox-X can periodically save emulator state:

```ini
[dosbox]
autosave=5 1-10
# Save every 5 seconds to slots 1-10
```

On crash, you can load a recent state to see what happened.

---

## Recommended Implementation Plan

### Phase 1: Screen Capture (Quick Win)

1. Add `capture_dosbox_window()` function to `test.py`
2. Add `run_dosbox_with_crash_capture()` wrapper
3. Modify `run_lib_test()` and other test functions to use it
4. Add `--debug` flag to run in visible mode with crash capture

### Phase 2: Serial Logging (Better Debugging)

1. Create `dosbox/dosbox-x.conf` with serial logging enabled
2. Add serial debug functions to `rt/dossys.c` or `rt/d32lib.asm`
3. Add debug output calls at key points in the runtime
4. Modify test.py to read and display serial logs

### Phase 3: Enhanced Debugging

1. Add periodic screenshot capture (every N seconds)
2. Integrate DOSBox-X debugger for interactive debugging
3. Add state save/restore for crash analysis

---

## Quick Test

To test screen capture immediately (before full implementation):

```bash
# Terminal 1: Run DOSBox-X in visible mode
cd /Users/alim/work/other/d32
/opt/homebrew/bin/dosbox-x -conf dosbox/dosbox.conf

# Terminal 2: While DOSBox is running, capture screenshot
screencapture -x ~/dosbox_test.png && open ~/dosbox_test.png
```

---

## Files to Modify

| File | Changes |
|------|---------|
| `dosbox/test.py` | Add crash capture functions, `--debug` flag, use correct config |
| `dosbox/dosbox-x.conf` | ✅ Already updated with serial logging |
| `dosbox/dosbox-x-debug.conf` | ✅ Created - enhanced debug config |
| `rt/dossys.c` | Add `debug_serial()` function |
| `rt/d32lib.asm` | Add serial debug routines (assembly) |
| `include/d32.h` | Declare debug functions |

---

## Important: Config File Selection

Currently `test.py` uses `dosbox.conf` for all emulators. For DOSBox-X features (serial logging, etc.), we need to:

1. Detect if DOSBox-X is being used
2. Use `dosbox-x.conf` (or `dosbox-x-debug.conf`) instead

```python
# In test.py, modify config selection:
def get_dosbox_config(dosbox_exe: Path) -> Path:
    """Get appropriate config file based on emulator."""
    if "dosbox-x" in str(dosbox_exe).lower():
        # DOSBox-X - use enhanced config
        return DOSBOX_DIR / "dosbox-x.conf"
    else:
        # Regular DOSBox
        return DOSBOX_DIR / "dosbox.conf"
```

---

## Serial Log Location

When using `serial1=file:serial_debug.log`, the log file is created in DOSBox-X's **working directory**, which is set by the `cwd` parameter in `subprocess.run()`.

In `test.py`, this is `DOSBOX_DIR` (`/Users/alim/work/other/d32/dosbox/`).

To put the log in the test output directory instead:

```python
# In test.py, generate config dynamically or use absolute path
serial_log_path = output_dir / "serial_debug.log"
# Then either:
# 1. Generate a temp config with: serial1=file:{serial_log_path}
# 2. Or change cwd to output_dir
```

