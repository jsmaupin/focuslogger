const std = @import("std");
const windows = std.os.windows;

// ── Windows constants ────────────────────────────────────────────────────────
const EVENT_SYSTEM_FOREGROUND: u32 = 0x0003;
const WINEVENT_OUTOFCONTEXT: u32 = 0x0000;
const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;
const CP_UTF8: u32 = 65001;

const FILE_APPEND_DATA: u32 = 0x0004;
const FILE_SHARE_READ: u32 = 0x00000001;
const FILE_SHARE_WRITE: u32 = 0x00000002;
const OPEN_ALWAYS: u32 = 4;
const FILE_ATTRIBUTE_NORMAL: u32 = 0x00000080;

// ── Windows types ────────────────────────────────────────────────────────────
const HWINEVENTHOOK = usize;

const SYSTEMTIME = extern struct {
    wYear: u16,
    wMonth: u16,
    wDayOfWeek: u16,
    wDay: u16,
    wHour: u16,
    wMinute: u16,
    wSecond: u16,
    wMilliseconds: u16,
};

const POINT = extern struct { x: i32, y: i32 };

const MSG = extern struct {
    hwnd: ?windows.HWND,
    message: u32,
    wParam: usize,
    lParam: isize,
    time: u32,
    pt: POINT,
};

const WINEVENTPROC = *const fn (
    hWinEventHook: HWINEVENTHOOK,
    event: u32,
    hwnd: ?windows.HWND,
    idObject: i32,
    idChild: i32,
    idEventThread: u32,
    dwmsEventTime: u32,
) callconv(.winapi) void;

// ── Win32 imports ────────────────────────────────────────────────────────────
extern "user32" fn SetWinEventHook(
    eventMin: u32,
    eventMax: u32,
    hmodWinEventProc: ?windows.HMODULE,
    pfnWinEventProc: WINEVENTPROC,
    idProcess: u32,
    idThread: u32,
    dwFlags: u32,
) callconv(.winapi) HWINEVENTHOOK;

extern "user32" fn UnhookWinEvent(hWinEventHook: HWINEVENTHOOK) callconv(.winapi) i32;

extern "user32" fn GetWindowTextW(
    hWnd: windows.HWND,
    lpString: [*]u16,
    nMaxCount: c_int,
) callconv(.winapi) c_int;

extern "user32" fn GetWindowThreadProcessId(
    hWnd: windows.HWND,
    lpdwProcessId: ?*u32,
) callconv(.winapi) u32;

extern "user32" fn GetMessageW(
    lpMsg: *MSG,
    hWnd: ?windows.HWND,
    wMsgFilterMin: u32,
    wMsgFilterMax: u32,
) callconv(.winapi) i32;

extern "user32" fn TranslateMessage(lpMsg: *const MSG) callconv(.winapi) i32;
extern "user32" fn DispatchMessageW(lpMsg: *const MSG) callconv(.winapi) isize;

extern "kernel32" fn CreateFileW(
    lpFileName: [*:0]const u16,
    dwDesiredAccess: u32,
    dwShareMode: u32,
    lpSecurityAttributes: ?*anyopaque,
    dwCreationDisposition: u32,
    dwFlagsAndAttributes: u32,
    hTemplateFile: ?windows.HANDLE,
) callconv(.winapi) ?windows.HANDLE;

extern "kernel32" fn WriteFile(
    hFile: windows.HANDLE,
    lpBuffer: [*]const u8,
    nNumberOfBytesToWrite: u32,
    lpNumberOfBytesWritten: ?*u32,
    lpOverlapped: ?*anyopaque,
) callconv(.winapi) i32;

extern "kernel32" fn OpenProcess(
    dwDesiredAccess: u32,
    bInheritHandle: i32,
    dwProcessId: u32,
) callconv(.winapi) ?windows.HANDLE;

extern "kernel32" fn QueryFullProcessImageNameW(
    hProcess: windows.HANDLE,
    dwFlags: u32,
    lpExeName: [*]u16,
    lpdwSize: *u32,
) callconv(.winapi) i32;

extern "kernel32" fn GetLocalTime(lpSystemTime: *SYSTEMTIME) callconv(.winapi) void;
extern "kernel32" fn CloseHandle(hObject: windows.HANDLE) callconv(.winapi) i32;

extern "kernel32" fn WideCharToMultiByte(
    CodePage: u32,
    dwFlags: u32,
    lpWideCharStr: [*]const u16,
    cchWideChar: c_int,
    lpMultiByteStr: ?[*]u8,
    cbMultiByte: c_int,
    lpDefaultChar: ?*const u8,
    lpUsedDefaultChar: ?*i32,
) callconv(.winapi) c_int;

// ── Globals ──────────────────────────────────────────────────────────────────
var g_log_handle: ?windows.HANDLE = null;

// ── Helpers ──────────────────────────────────────────────────────────────────

/// Convert UTF-16LE → UTF-8 into `dest` using the OS codec.
fn wideToUtf8(dest: []u8, src: []const u16) []const u8 {
    if (src.len == 0) return dest[0..0];
    const n = WideCharToMultiByte(
        CP_UTF8, 0,
        src.ptr, @intCast(src.len),
        dest.ptr, @intCast(dest.len),
        null, null,
    );
    return dest[0..@intCast(@max(0, n))];
}

/// Format a log line into a stack buffer, write it to the file and stderr.
fn writeLog(comptime fmt: []const u8, args: anytype) void {
    var buf: [2048]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, fmt, args) catch return;
    if (g_log_handle) |handle| {
        var written: u32 = 0;
        _ = WriteFile(handle, line.ptr, @intCast(line.len), &written, null);
    }
    std.debug.print("{s}", .{line});
}

// ── WinEvent callback ────────────────────────────────────────────────────────

fn onFocusChange(
    _: HWINEVENTHOOK,
    _: u32,
    hwnd: ?windows.HWND,
    _: i32,
    _: i32,
    _: u32,
    _: u32,
) callconv(.winapi) void {
    const window = hwnd orelse return;

    // Timestamp
    var st: SYSTEMTIME = undefined;
    GetLocalTime(&st);

    // Window title
    var title_w: [512]u16 = undefined;
    const title_len = GetWindowTextW(window, &title_w, @intCast(title_w.len));
    var title_utf8: [1024]u8 = undefined;
    const title = wideToUtf8(&title_utf8, title_w[0..@intCast(@max(0, title_len))]);

    // Process name from the window's PID
    var pid: u32 = 0;
    _ = GetWindowThreadProcessId(window, &pid);

    var proc_utf8: [1024]u8 = undefined;
    var proc_name: []const u8 = "unknown";

    if (pid != 0) {
        if (OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid)) |proc| {
            defer _ = CloseHandle(proc);
            var path_w: [512]u16 = undefined;
            var path_len: u32 = @intCast(path_w.len);
            if (QueryFullProcessImageNameW(proc, 0, &path_w, &path_len) != 0) {
                const full = wideToUtf8(&proc_utf8, path_w[0..@intCast(path_len)]);
                proc_name = if (std.mem.lastIndexOfScalar(u8, full, '\\')) |i|
                    full[i + 1 ..]
                else
                    full;
            }
        }
    }

    writeLog(
        "[{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}] \"{s}\" | {s}\n",
        .{ st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond, title, proc_name },
    );
}

// ── Entry point ──────────────────────────────────────────────────────────────

// Relative path; CreateFileW resolves against the process CWD on Windows.
const LOG_FILE_W = std.unicode.utf8ToUtf16LeStringLiteral("focus_log.txt");

pub fn main() !void {
    // FILE_APPEND_DATA + OPEN_ALWAYS = create-or-open, all writes go to end.
    const handle = CreateFileW(
        LOG_FILE_W,
        FILE_APPEND_DATA,
        FILE_SHARE_READ | FILE_SHARE_WRITE,
        null,
        OPEN_ALWAYS,
        FILE_ATTRIBUTE_NORMAL,
        null,
    ) orelse return error.OpenLogFailed;
    defer _ = CloseHandle(handle);
    g_log_handle = handle;

    var st: SYSTEMTIME = undefined;
    GetLocalTime(&st);
    writeLog(
        "=== FocusLogger started {d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2} ===\n",
        .{ st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond },
    );

    // Install the accessibility hook for foreground-window changes.
    const hook = SetWinEventHook(
        EVENT_SYSTEM_FOREGROUND,
        EVENT_SYSTEM_FOREGROUND,
        null,           // null because WINEVENT_OUTOFCONTEXT
        onFocusChange,
        0, 0,           // all processes, all threads
        WINEVENT_OUTOFCONTEXT,
    );
    if (hook == 0) return error.HookFailed;
    defer _ = UnhookWinEvent(hook);

    std.debug.print("FocusLogger running — appending to focus_log.txt\nCtrl+C to stop.\n", .{});

    // WinEvent callbacks are delivered via the message loop.
    var msg: MSG = undefined;
    while (GetMessageW(&msg, null, 0, 0) > 0) {
        _ = TranslateMessage(&msg);
        _ = DispatchMessageW(&msg);
    }
}
