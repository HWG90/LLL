/* Screenshot backend for the mingw (Proton) build of the external service: Wine has no Windows.Graphics.Capture
 * (its graphicscapture.dll is a stub), so every request ends with ERROR_NOT_SUPPORTED, the result the MSVC/WGC
 * build gives on Proton and the in-process service gives everywhere (steam_inproc.c). The MSVC build keeps
 * steam_screenshot.cpp. */
#include "steam_screenshot.h"
DWORD lll_steam_screenshot_capture(const LLLScreenshotRequest *request, LLLScreenshotResult *result) {
    (void)request;
    if (result) { result->error = ERROR_NOT_SUPPORTED; result->width = result->height = result->elapsed_ms = 0; }
    return ERROR_NOT_SUPPORTED;
}
