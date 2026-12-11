from pathlib import Path
import sys

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
source = (root / "kexts/NVRM/NVRM.cpp").read_text(encoding="utf-8")


def function(marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for pos in range(opening, len(source)):
        if source[pos] == "{":
            depth += 1
        elif source[pos] == "}":
            depth -= 1
            if depth == 0:
                return source[start:pos + 1]
    raise AssertionError(f"unclosed function: {marker}")


requested = function("bool NVRM::nvrmS3FixRequested() const")
enabled = function("bool NVRM::nvrmS3FixEnabled() const")
suspend = function("bool NVRM::gpuSuspend(bool runtime)")
resume = function("bool NVRM::gpuResume(bool runtime)")
clear = function("void NVRM::clearS3PanelState()")
restore = function("void NVRM::restoreS3PanelState()")
notify = function("void NVRM::notifyFramebuffers(uintptr_t state, bool s3Wake)")
rtd3 = function("nv_rtd3_ops NVRM::rtd3Ops()")
stop = function("void NVRM::stop(IOService *provider)")
free = function("void NVRM::free()")

assert 'PE_parse_boot_argn("nvrms3fix"' in requested
assert 'PE_parse_boot_argn("nvrmloqs3"' in requested
assert 'getProperty("IOPMDeepIdleSupported") == kOSBooleanFalse' in requested
assert "configRead16" not in requested
assert "nvrmS3FixRequested() && fPCI->configRead16(0x00) == 0x10de" in enabled
assert "if (!runtime) saveS3PanelState();" in suspend
assert "const bool s3Wake = !runtime && nvrmS3FixRequested();" in resume
assert "nvrmS3FixEnabled" not in resume
assert "if (!ok && s3Wake)" in resume
assert "attempt <= 10" in resume and "IOSleep(50);" in resume
assert "if (runtime && st != NV_OK) gpuResume(true);" in suspend
assert "gpuResume(true)" in rtd3
assert "notifyFramebuffers(ok ? 1 : 2, ok && s3Wake);" in resume
assert "void *s3WakeParam = state == 1 && s3Wake ? (void *)1 : nullptr;" in notify
assert "(void *)state, s3WakeParam" in notify
assert "OSSafeReleaseNULL(fS3PanelState.muxDevice);" in clear
assert "OSSafeReleaseNULL(fS3PanelState.gpuAcpi);" in clear
assert "fS3PanelState = {};" in clear
assert "if (ok && s3Wake) restoreS3PanelState();" in resume
assert "else clearS3PanelState();" in resume
assert "OSSafeReleaseNULL(gpuAcpi);" in restore and "mux->release();" in restore
assert "clearS3PanelState();" in stop and "clearS3PanelState();" in free
assert stop.index("PMstop()") < stop.index("clearS3PanelState();")
assert "if (!ok && nvrmS3FixEnabled())" not in resume
print("PASS: S3 opt-in, non-RTD3 retry, framebuffer wake flag, and ACPI reference cleanup")
