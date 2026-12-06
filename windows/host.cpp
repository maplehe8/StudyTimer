#ifndef UNICODE
#define UNICODE
#endif
#define _UNICODE
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <windowsx.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <strsafe.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <mmsystem.h>
#include <commdlg.h>
#include <WebView2.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>
#include "web_guids.h"
#include "transition.h"
#include "guest_glass.h"
GuestGlass guestGlass;
TrayTransition trayAnimation;
void beginHide();
long long deadlineMs = 0;

using std::wstring;
constexpr UINT trayEvent = WM_APP + 1;
constexpr UINT_PTR wakeTimer = 1, transitionTimer = 2, drawerTimer = 3;
HWND windowHandle;
HINSTANCE instance;
ICoreWebView2Controller *controller = nullptr;
ICoreWebView2 *web = nullptr;
wstring appDir, dataDir, stateFile, iniFile, caption = L"25:00  Focus", actionText = L"Start";
bool running = false, canAct = true, showTime = true, expanded = false, darkMode = false, usingGlass = true,
     initialized = false;
int baseHeight = 366, transition = 0;
UINT taskbarCreated;
ULONGLONG began;
RECT savedFrame{}, destination{}, drawerFrom{}, drawerTo{};
HICON timeIcon = nullptr, brandIcon = nullptr;
NOTIFYICONDATAW tray{}, countdown{};
int px(int dp) { return MulDiv(dp, GetDpiForWindow(windowHandle), 96); }
int dip(int p) { return MulDiv(p, 96, GetDpiForWindow(windowHandle)); }
int width(RECT r) { return r.right - r.left; }
int height(RECT r) { return r.bottom - r.top; }
RECT workArea(RECT r) {
    MONITORINFO m{sizeof(m)};
    GetMonitorInfoW(MonitorFromRect(&r, MONITOR_DEFAULTTONEAREST), &m);
    return m.rcWork;
}
RECT frame() {
    RECT r;
    GetWindowRect(windowHandle, &r);
    return r;
}
void place(RECT r) {
    SetWindowPos(windowHandle, HWND_TOPMOST, r.left, r.top, width(r), height(r),
                 SWP_NOACTIVATE | SWP_NOOWNERZORDER);
}
RECT constrain(RECT r, RECT area) {
    int w = std::min(width(r), width(area)), h = std::min(height(r), height(area));
    int x = std::clamp<int>(r.left, area.left, area.right - w),
        y = std::clamp<int>(r.top, area.top, area.bottom - h);
    return {x, y, x + w, y + h};
}
wstring utf16(const std::string &s) {
    int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
    wstring result(n, L'\0');
    if (n)
        MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), result.data(), n);
    return result;
}
std::string utf8(const wstring &s) {
    int n = WideCharToMultiByte(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0, nullptr, nullptr);
    std::string result(n, '\0');
    if (n)
        WideCharToMultiByte(CP_UTF8, 0, s.data(), (int)s.size(), result.data(), n, nullptr, nullptr);
    return result;
}
std::string readFile(const wstring &path) {
    HANDLE f = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
    if (f == INVALID_HANDLE_VALUE)
        return {};
    DWORD n = GetFileSize(f, nullptr), got = 0;
    std::string s;
    if (n < 256 * 1024) {
        s.resize(n);
        ReadFile(f, s.data(), n, &got, nullptr);
        s.resize(got);
    }
    CloseHandle(f);
    return s;
}
void save(const wstring &text) {
    auto bytes = utf8(text);
    if (bytes.size() > 256 * 1024)
        return;
    wstring tmp = stateFile + L".tmp";
    HANDLE f =
        CreateFileW(tmp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (f == INVALID_HANDLE_VALUE)
        return;
    DWORD written = 0;
    bool ok = WriteFile(f, bytes.data(), (DWORD)bytes.size(), &written, nullptr) && written == bytes.size();
    CloseHandle(f);
    if (ok)
        MoveFileExW(tmp.c_str(), stateFile.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
}
void send(const wstring &text) {
    if (web)
        web->PostWebMessageAsString(text.c_str());
}
bool motion() {
    BOOL enabled = TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0);
    return enabled;
}
bool detectVirtualDisplay() {
    DISPLAY_DEVICEW display{sizeof(display)};
    for (DWORD i = 0; EnumDisplayDevicesW(nullptr, i, &display, 0); ++i) {
        if ((display.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE) != 0)
            return wcsstr(display.DeviceString, L"VirtIO") || wcsstr(display.DeviceString, L"Basic Display");
        display.cb = sizeof(display);
    }
    return false;
}
bool virtualDisplay() {
    static const bool value = detectVirtualDisplay();
    return value;
}
void roundVirtualWindow(HWND h, int w, int height) {
    if (w <= 0 || height <= 0 || IsIconic(h)) return;
    // Continuous corners join the straight sides with zero curvature.
    const double r = std::min({double(MulDiv(28, GetDpiForWindow(h), 96)), w / 2., height / 2.});
    POINT edge[68];
    for (int corner = 0; corner < 4; ++corner) {
        const double cx = (corner == 0 || corner == 3) ? w - r : r;
        const double cy = corner < 2 ? height - r : r;
        for (int step = 0; step <= 16; ++step) {
            const double angle = (corner + step / 16.) * 1.5707963267948966;
            auto curve = [r](double v) { return r * std::copysign(std::pow(std::abs(v), .72), v); };
            edge[17 * corner + step] = {LONG(std::lround(cx + curve(std::cos(angle)))),
                                        LONG(std::lround(cy + curve(std::sin(angle))))};
        }
    }
    HRGN region = CreatePolygonRgn(edge, 68, WINDING);
    if (region && !SetWindowRgn(h, region, TRUE)) DeleteObject(region);
}
void clearGlassFrame(HWND h) {
    // A child-clipped paint DC leaves the old sizing frame behind the transparent WebView.
    // Clear the full redirection surface, including the transparent window margins.
    HDC dc = GetDCEx(h, nullptr, DCX_WINDOW | DCX_CACHE);
    if (!dc) return;
    RECT r{};
    GetWindowRect(h, &r);
    PatBlt(dc, 0, 0, width(r), height(r), BLACKNESS);
    ReleaseDC(h, dc);
}
void syncGlass() {
    if (windowHandle && virtualDisplay())
        guestGlass.sync(windowHandle, initialized && !transition && usingGlass);
}
void sizeWeb() {
    if (!controller)
        return;
    RECT r;
    GetClientRect(windowHandle, &r);
    controller->put_Bounds(r);
    if (!transition && !expanded && !GetPropW(windowHandle, L"DrawerAnimation"))
        baseHeight = dip(height(r));
    if (initialized && !transition)
        send(L"height:" + std::to_wstring(baseHeight));
}
void appearance() {
    BOOL dark = darkMode;
    int backdrop = usingGlass ? 3 : 1, corner = 2;
    DWORD border = 0xfffffffe;
    if (virtualDisplay()) {
        // A display-only adapter does not implement the transient-window backdrop.
        // Use DWM's client-area transparency on that display.
        backdrop = 1;
    }
    DwmSetWindowAttribute(windowHandle, 20, &dark, sizeof(dark));
    DwmSetWindowAttribute(windowHandle, 38, &backdrop, sizeof(backdrop));
    DwmSetWindowAttribute(windowHandle, 33, &corner, sizeof(corner));
    DwmSetWindowAttribute(windowHandle, 34, &border, sizeof(border));
    MARGINS margins{-1, -1, -1, -1};
    DwmExtendFrameIntoClientArea(windowHandle, &margins);
    if (virtualDisplay()) {
        DWM_BLURBEHIND effect{};
        effect.dwFlags = DWM_BB_ENABLE;
        effect.fEnable = usingGlass;
        DwmEnableBlurBehindWindow(windowHandle, &effect);
    }
    clearGlassFrame(windowHandle);
    InvalidateRect(windowHandle, nullptr, TRUE);
    syncGlass();
}
void toggleDrawer(bool open) {
    if (expanded == open)
        return;
    KillTimer(windowHandle, drawerTimer);
    expanded = open;
    drawerFrom = frame();
    RECT area = workArea(drawerFrom);
    int room = std::max(0, int(area.bottom - drawerFrom.top - px(baseHeight)));
    int h = px(baseHeight) + (open ? std::min(px(340), room) : 0);
    send(open && room < px(168) ? L"drawerFit:small" : L"drawerFit:normal");
    drawerTo = constrain({drawerFrom.left, drawerFrom.top, drawerFrom.right, drawerFrom.top + h}, area);
    SetPropW(windowHandle, L"DrawerAnimation", (HANDLE)1);
    SetPropW(windowHandle, L"DrawerStart", (HANDLE)(UINT_PTR)GetTickCount());
    if (!motion()) {
        place(drawerTo);
        RemovePropW(windowHandle, L"DrawerAnimation");
        sizeWeb();
        return;
    }
    SetTimer(windowHandle, drawerTimer, 12, nullptr);
}
RECT blend(RECT a, RECT b, double t) {
    auto mix = [t](LONG x, LONG y) { return LONG(std::lround(x + (y - x) * t)); };
    return {mix(a.left, b.left), mix(a.top, b.top), mix(a.right, b.right), mix(a.bottom, b.bottom)};
}
void startPanelTransition(bool show) {
    if (transition && (transition > 0) == show)
        return;
    if (!transition && !!IsWindowVisible(windowHandle) == show) {
        if (show)
            SetForegroundWindow(windowHandle);
        return;
    }
    KillTimer(windowHandle, transitionTimer);
    if (GetPropW(windowHandle, L"DrawerAnimation")) {
        KillTimer(windowHandle, drawerTimer);
        place(drawerTo);
        RemovePropW(windowHandle, L"DrawerAnimation");
    }
    if (!transition && !show)
        savedFrame = frame();
    RECT compact;
    NOTIFYICONIDENTIFIER id{sizeof(id), windowHandle, 1, {}};
    if (FAILED(Shell_NotifyIconGetRect(&id, &compact))) {
        auto area = workArea(savedFrame);
        compact = {area.right - 36, area.bottom - 5, area.right - 18, area.bottom + 3};
    }
    POINT target{(compact.left + compact.right) / 2, (compact.top + compact.bottom) / 2};
    destination = {target.x - 5, target.y - 3, target.x + 5, target.y + 3};
    transition = show ? 1 : -1;
    began = GetTickCount64();
    if (motion() && trayAnimation.available()) {
        trayAnimation.draw(savedFrame, destination, show ? 1 : 0);
        ShowWindow(windowHandle, SW_HIDE);
    } else if (show) {
        place(destination);
        ShowWindow(windowHandle, SW_SHOWNOACTIVATE);
    }
    if (!motion()) {
        ShowWindow(windowHandle, show ? SW_SHOWNOACTIVATE : SW_HIDE);
        place(savedFrame);
        transition = 0;
        sizeWeb();
        return;
    }
    SetTimer(windowHandle, transitionTimer, 12, nullptr);
}
void showPanel(bool show) {
    if (show) {
        trayAnimation.invalidate();
        startPanelTransition(true);
    } else
        beginHide();
}
void togglePanel() { showPanel(transition ? transition < 0 : !IsWindowVisible(windowHandle)); }
HICON countGlyph() {
    int size = 32;
    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = size;
    bmi.bmiHeader.biHeight = -size;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    void *bits;
    HDC dc = CreateCompatibleDC(nullptr);
    HBITMAP bmp = CreateDIBSection(dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0),
            old = (HBITMAP)SelectObject(dc, bmp);
    ZeroMemory(bits, size * size * 4);
    HFONT font = CreateFontW(-15, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET, 0, 0,
                             ANTIALIASED_QUALITY, 0, L"Segoe UI");
    auto oldFont = SelectObject(dc, font);
    SetTextColor(dc, RGB(255, 255, 255));
    SetBkMode(dc, TRANSPARENT);
    auto colon = caption.find(L':');
    if (colon != wstring::npos) {
        RECT r{0, 0, 32, 16};
        DrawTextW(dc, caption.c_str(), int(colon), &r, DT_SINGLELINE | DT_CENTER | DT_VCENTER);
        r.top = 15;
        r.bottom = 32;
        DrawTextW(dc, caption.c_str() + colon + 1, 2, &r, DT_CENTER | DT_SINGLELINE | DT_VCENTER);
    }
    GdiFlush();
    DWORD light = 0, bytes = sizeof(light);
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &bytes);
    auto pixels = (DWORD *)bits;
    for (int i = 0; i < size * size; i++) {
        DWORD a = pixels[i] & 255;
        pixels[i] = a << 24 | (light ? 0 : pixels[i] & 0xffffff);
    }
    SelectObject(dc, oldFont);
    DeleteObject(font);
    SelectObject(dc, old);
    DeleteDC(dc);
    HBITMAP mask = CreateBitmap(size, size, 1, 1, nullptr);
    ICONINFO info{TRUE, 0, 0, mask, bmp};
    auto result = CreateIconIndirect(&info);
    DeleteObject(mask);
    DeleteObject(bmp);
    return result;
}
HICON trayTimerIcon(bool lightTaskbar) {
    if (lightTaskbar)
        return CopyIcon(brandIcon);
    constexpr int size = 32;
    Gdiplus::Bitmap mask(size, size, PixelFormat32bppARGB);
    Gdiplus::Bitmap original(brandIcon);
    {
        Gdiplus::Graphics graphics(&mask);
        graphics.DrawImage(&original, 0, 0, size, size);
    }
    BYTE alpha[size][size]{};
    for (int y = 0; y < size; ++y)
        for (int x = 0; x < size; ++x) {
            Gdiplus::Color sample;
            mask.GetPixel(x, y, &sample);
            alpha[y][x] = sample.GetA();
        }
    // Keep the ink black. A one-pixel keyline preserves it on a dark taskbar.
    for (int y = 1; y < size - 1; ++y)
        for (int x = 1; x < size - 1; ++x) {
            int ink = alpha[y][x];
            int edge = std::max({ink, int(alpha[y][x-1]), int(alpha[y][x+1]),
                                 int(alpha[y-1][x]), int(alpha[y+1][x])});
            BYTE light = edge ? BYTE(235 * (edge - ink) / edge) : 0;
            mask.SetPixel(x, y, Gdiplus::Color(BYTE(edge), light, light, light));
        }
    HICON icon = nullptr;
    mask.GetHICON(&icon);
    return icon;
}
void updateTray(bool add = false) {
    static bool countAdded = false;
    tray.cbSize = sizeof(tray);
    tray.hWnd = windowHandle;
    tray.uID = 1;
    tray.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    tray.uCallbackMessage = trayEvent;
    static HICON templateIcons[2] = {trayTimerIcon(false), trayTimerIcon(true)};
    DWORD light = 0, n = sizeof(light);
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &n);
    tray.hIcon = templateIcons[light ? 1 : 0] ? templateIcons[light ? 1 : 0] : brandIcon;
    StringCchCopyW(tray.szTip, 128, caption.c_str());
    Shell_NotifyIconW(add ? NIM_ADD : NIM_MODIFY, &tray);
    countdown = tray;
    countdown.uID = 2;
    if (showTime && caption.find(L':') != wstring::npos) {
        auto icon = countGlyph();
        countdown.hIcon = icon;
        Shell_NotifyIconW((add || !countAdded) ? NIM_ADD : NIM_MODIFY, &countdown);
        if (timeIcon)
            DestroyIcon(timeIcon);
        timeIcon = icon;
        countAdded = true;
    } else if (countAdded) {
        Shell_NotifyIconW(NIM_DELETE, &countdown);
        countAdded = false;
    }
}
void contextMenu() {
    HMENU menu = CreatePopupMenu();
    AppendMenuW(menu, MF_STRING, 1, IsWindowVisible(windowHandle) ? L"Hide Timer" : L"Show Timer");
    if (canAct) {
        AppendMenuW(menu, MF_STRING, 2, actionText.c_str());
        AppendMenuW(menu, MF_STRING, 3, L"Skip to Next Period");
    }
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING | (showTime ? MF_CHECKED : 0), 4, L"Show Countdown in Notification Area");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, 5, L"Quit StudyTimer");
    POINT p;
    GetCursorPos(&p);
    SetForegroundWindow(windowHandle);
    int choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, p.x, p.y, 0, windowHandle, nullptr);
    DestroyMenu(menu);
    if (choice == 1)
        togglePanel();
    if (choice == 2)
        send(L"toggle");
    if (choice == 3)
        send(L"skip");
    if (choice == 4)
        send(L"traytime");
    if (choice == 5)
        DestroyWindow(windowHandle);
    PostMessageW(windowHandle, WM_NULL, 0, 0);
}
ULONGLONG wallMilliseconds() {
    FILETIME now;
    GetSystemTimeAsFileTime(&now);
    ULARGE_INTEGER u;
    u.LowPart = now.dwLowDateTime;
    u.HighPart = now.dwHighDateTime;
    return (u.QuadPart - 116444736000000000ULL) / 10000;
}
const std::vector<wstring> &installedTones() {
    static const std::vector<wstring> sounds = [] {
        wchar_t system[MAX_PATH];
        GetWindowsDirectoryW(system, MAX_PATH);
        WIN32_FIND_DATAW data{};
        std::vector<wstring> names;
        HANDLE search = FindFirstFileW((wstring(system) + L"\\Media\\*.wav").c_str(), &data);
        if (search != INVALID_HANDLE_VALUE) {
            do {
                wstring file = data.cFileName;
                if (!(data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) && file.size() > 4)
                    names.push_back(file.substr(0, file.size() - 4));
            } while (FindNextFileW(search, &data));
            FindClose(search);
        }
        std::sort(names.begin(), names.end());
        return names;
    }();
    return sounds;
}
bool previewingSound = false;
void stopPreview() {
    if (previewingSound) {
        previewingSound = false;
        mciSendStringW(L"close IntervalSound", nullptr, 0, nullptr);
        send(L"previewing:0");
    }
}
void sound(const wstring &args, bool preview = false) {
    stopPreview();
    auto sep = args.rfind(L':');
    if (sep == wstring::npos)
        return;
    auto tone = args.substr(0, sep);
    const auto &names = installedTones();
    if (std::find(names.begin(), names.end(), tone) == names.end())
        return;
    int vol = std::clamp(_wtoi(args.substr(sep + 1).c_str()), 0, 100);
    wchar_t sys[MAX_PATH];
    GetWindowsDirectoryW(sys, MAX_PATH);
    wstring filename = wstring(sys) + L"\\Media\\" + tone + L".wav";
    mciSendStringW(L"close IntervalSound", nullptr, 0, nullptr);
    if (mciSendStringW((L"open \"" + filename + L"\" type mpegvideo alias IntervalSound").c_str(), nullptr, 0,
                       nullptr) == 0) {
        mciSendStringW((L"setaudio IntervalSound volume to " + std::to_wstring(vol * 10)).c_str(), nullptr, 0,
                       nullptr);
        if (mciSendStringW(L"play IntervalSound from 0 notify", nullptr, 0, windowHandle) == 0 && preview) {
            previewingSound = true;
            send(L"previewing:1");
        }
    }
}
void receive(const wstring &m) {
    if (m == L"ready") {
        initialized = true;
        syncGlass();
        send(L"height:" + std::to_wstring(baseHeight));
        send(L"init:" + utf16(readFile(stateFile)));
        wstring list = L"tones:";
        for (auto &name : installedTones()) {
            if (list.size() > 6)
                list += L"\n";
            list += name;
        }
        send(list);
    } else if (m.rfind(L"store:", 0) == 0)
        save(m.substr(6));
    else if (m.rfind(L"alarm:", 0) == 0) {
        KillTimer(windowHandle, wakeTimer);
        auto deadline = _wtoi64(m.c_str() + 6);
        deadlineMs = deadline;
        KillTimer(windowHandle, 4);
        if (deadline > 0)
            SetTimer(windowHandle, 4, 250, nullptr);
        if (deadline > 0) {
            auto delay = deadline - (long long)wallMilliseconds();
            SetTimer(windowHandle, wakeTimer, (UINT)std::clamp<long long>(delay + 2, 10, 0x7fffffff),
                     nullptr);
        }
    } else if (m.rfind(L"status:", 0) == 0) {
        std::vector<wstring> parts;
        size_t start = 7;
        while (start <= m.size()) {
            auto pos = m.find(L'|', start);
            parts.push_back(m.substr(start, pos - start));
            if (pos == wstring::npos)
                break;
            start = pos + 1;
        }
        if (parts.size() == 5) {
            running = parts[0] == L"1";
            canAct = parts[1] == L"1";
            showTime = parts[2] == L"1";
            caption = parts[3];
            actionText = parts[4];
            updateTray();
        }
    } else if (m == L"hide")
        showPanel(false);
    else if (m == L"show")
        showPanel(true);
    else if (m == L"drag" || m.rfind(L"resize:", 0) == 0) {
        int ht = m == L"drag" ? HTCAPTION : _wtoi(m.c_str() + 7);
        if (ht == HTCAPTION || (ht >= HTLEFT && ht <= HTBOTTOMRIGHT)) {
            ReleaseCapture();
            POINT p;
            GetCursorPos(&p);
            PostMessageW(windowHandle, WM_NCLBUTTONDOWN, ht, MAKELPARAM(p.x, p.y));
        }
    } else if (m.rfind(L"drawer:", 0) == 0)
        toggleDrawer(m == L"drawer:1");
    else if (m.rfind(L"material:", 0) == 0 && m.size() == 12) {
        darkMode = m[9] == L'1';
        usingGlass = m[11] == L'1';
        appearance();
    } else if (m == L"preview:stop") stopPreview();
    else if (m.rfind(L"preview:", 0) == 0) sound(m.substr(8),true);
    else if (m.rfind(L"previewVolume:", 0) == 0 && previewingSound) {
        int vol = std::clamp(_wtoi(m.c_str()+14),0,100);
        mciSendStringW((L"setaudio IntervalSound volume to " + std::to_wstring(vol*10)).c_str(),nullptr,0,nullptr);
    } else if (m.rfind(L"sound:", 0) == 0)
        sound(m.substr(6));
    else if (m.rfind(L"color:#", 0) == 0) {
        static COLORREF custom[16]{};
        unsigned c = wcstoul(m.c_str() + 7, nullptr, 16);
        CHOOSECOLORW cc{sizeof(cc)};
        cc.hwndOwner = windowHandle;
        cc.rgbResult = RGB(c >> 16, (c >> 8) & 255, c & 255);
        cc.lpCustColors = custom;
        cc.Flags = CC_RGBINIT | CC_FULLOPEN;
        if (ChooseColorW(&cc)) {
            wchar_t s[20];
            swprintf(s, 20, L"color:#%02x%02x%02x", GetRValue(cc.rgbResult), GetGValue(cc.rgbResult),
                     GetBValue(cc.rgbResult));
            send(s);
        }
    }
}
template <typename T, typename A, typename B> struct Handler final : T {
    ULONG refs = 1;
    GUID iid;
    std::function<HRESULT(A, B)> callback;
    Handler(GUID id, std::function<HRESULT(A, B)> f) : iid(id), callback(std::move(f)) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **out) override {
        if (!out)
            return E_POINTER;
        *out = nullptr;
        if (IsEqualIID(id, IID_IUnknown) || IsEqualIID(id, iid)) {
            *out = static_cast<T *>(this);
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        ULONG n = --refs;
        if (!n)
            delete this;
        return n;
    }
    HRESULT STDMETHODCALLTYPE Invoke(A a, B b) override { return callback(a, b); }
};
struct PreviewHandler final : ICoreWebView2CapturePreviewCompletedHandler {
    ULONG refs = 1;
    IStream *stream;
    unsigned long long request;
    PreviewHandler(IStream *s, unsigned long long r) : stream(s), request(r) {}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **p) override {
        if (!p)
            return E_POINTER;
        *p = nullptr;
        if (IsEqualIID(id, IID_IUnknown) || IsEqualIID(id, guidPreviewHandler)) {
            *p = this;
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        auto n = --refs;
        if (!n) {
            stream->Release();
            delete this;
        }
        return n;
    }
    HRESULT STDMETHODCALLTYPE Invoke(HRESULT hr) override {
        if (trayAnimation.current(request)) {
            if (SUCCEEDED(hr))
                trayAnimation.capture(stream, darkMode);
            startPanelTransition(false);
        }
        return S_OK;
    }
};
void beginHide() {
    auto request = trayAnimation.invalidate();
    IStream *stream = nullptr;
    if (transition || !motion() || !web || FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream))) {
        startPanelTransition(false);
        return;
    }
    auto cb = new PreviewHandler(stream, request);
    auto hr = web->CapturePreview(COREWEBVIEW2_CAPTURE_PREVIEW_IMAGE_FORMAT_PNG, stream, cb);
    cb->Release();
    if (FAILED(hr))
        startPanelTransition(false);
}
void problem() {
    MessageBoxW(windowHandle, L"Install the Microsoft Edge WebView2 Runtime, then open StudyTimer again.",
                L"StudyTimer", MB_OK | MB_ICONINFORMATION);
    DestroyWindow(windowHandle);
}
void createWeb() {
    using Create = HRESULT(STDAPICALLTYPE *)(PCWSTR, PCWSTR, ICoreWebView2EnvironmentOptions *,
                                             ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *);
    HMODULE dll = LoadLibraryExW((appDir + L"\\WebView2Loader.dll").c_str(), nullptr,
                                 LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    auto create = dll ? (Create)GetProcAddress(dll, "CreateCoreWebView2EnvironmentWithOptions") : nullptr;
    if (!create) {
        problem();
        return;
    }
    using EnvHandler = Handler<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler, HRESULT,
                               ICoreWebView2Environment *>;
    using CtrlHandler = Handler<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler, HRESULT,
                                ICoreWebView2Controller *>;
    auto env =
        new EnvHandler(guidEnvironmentHandler, [](HRESULT err, ICoreWebView2Environment *e) -> HRESULT {
            if (FAILED(err) || !e) {
                problem();
                return S_OK;
            }
            auto cb = new CtrlHandler(
                guidControllerHandler, [](HRESULT err, ICoreWebView2Controller *c) -> HRESULT {
                    if (FAILED(err) || !c) {
                        problem();
                        return S_OK;
                    }
                    controller = c;
                    c->AddRef();
                    c->get_CoreWebView2(&web);
                    ICoreWebView2Controller2 *c2 = nullptr;
                    if (SUCCEEDED(c->QueryInterface(guidController2, (void **)&c2))) {
                        c2->put_DefaultBackgroundColor({0, 0, 0, 0});
                        c2->Release();
                    }
                    ICoreWebView2Settings *prefs = nullptr;
                    web->get_Settings(&prefs);
                    if (prefs) {
                        prefs->put_AreDefaultContextMenusEnabled(FALSE);
                        prefs->put_AreDevToolsEnabled(FALSE);
                        prefs->put_IsStatusBarEnabled(FALSE);
                        prefs->put_IsZoomControlEnabled(FALSE);
                        prefs->put_AreHostObjectsAllowed(FALSE);
                        prefs->Release();
                    }
                    using MsgHandler = Handler<ICoreWebView2WebMessageReceivedEventHandler, ICoreWebView2 *,
                                               ICoreWebView2WebMessageReceivedEventArgs *>;
                    auto msg = new MsgHandler(
                        guidMessageHandler,
                        [](ICoreWebView2 *, ICoreWebView2WebMessageReceivedEventArgs *a) -> HRESULT {
                            LPWSTR source = nullptr, text = nullptr;
                            if (SUCCEEDED(a->get_Source(&source)) && source &&
                                !wcscmp(source, L"about:blank") &&
                                SUCCEEDED(a->TryGetWebMessageAsString(&text)) && text)
                                receive(text);
                            CoTaskMemFree(source);
                            CoTaskMemFree(text);
                            return S_OK;
                        });
                    EventRegistrationToken token{};
                    web->add_WebMessageReceived(msg, &token);
                    msg->Release();
                    using NavHandler = Handler<ICoreWebView2NavigationStartingEventHandler, ICoreWebView2 *,
                                               ICoreWebView2NavigationStartingEventArgs *>;
                    auto nav = new NavHandler(
                        guidNavigationHandler,
                        [firstNavigation = true](ICoreWebView2 *, ICoreWebView2NavigationStartingEventArgs *a) mutable -> HRESULT {
                            // The fresh controller's first navigation loads the bundled document.
                            // Older runtimes describe NavigateToString using a data URI.
                            if (!firstNavigation)
                                a->put_Cancel(TRUE);
                            firstNavigation = false;
                            return S_OK;
                        });
                    web->add_NavigationStarting(nav, &token);
                    nav->Release();
                    HRSRC res = FindResourceW(instance, MAKEINTRESOURCEW(101), RT_RCDATA);
                    auto mem = LoadResource(instance, res);
                    std::string html((const char *)LockResource(mem), SizeofResource(instance, res));
                    sizeWeb();
                    web->NavigateToString(utf16(html).c_str());
                    return S_OK;
                });
            auto hr = e->CreateCoreWebView2Controller(windowHandle, cb);
            cb->Release();
            if (FAILED(hr))
                problem();
            return S_OK;
        });
    auto hr = create(nullptr, (dataDir + L"\\WebView").c_str(), nullptr, env);
    env->Release();
    if (FAILED(hr))
        problem();
}
IVirtualDesktopManager *desktops = nullptr;
void CALLBACK followDesktop(HWINEVENTHOOK, DWORD, HWND foreground, LONG, LONG, DWORD, DWORD) {
    if (!desktops || !foreground || foreground == windowHandle || !IsWindowVisible(windowHandle))
        return;
    BOOL current = TRUE;
    GUID id;
    if (SUCCEEDED(desktops->IsWindowOnCurrentVirtualDesktop(windowHandle, &current)) && !current &&
        SUCCEEDED(desktops->GetWindowDesktopId(foreground, &id)) && !IsEqualGUID(id, GUID_NULL)) {
        guestGlass.hide();
        desktops->MoveWindowToDesktop(windowHandle, id);
        guestGlass.moveToDesktop(desktops,id);
        syncGlass();
    }
}
void writePosition() {
    auto r = frame();
    for (auto pair : std::vector<std::pair<const wchar_t *, int>>{
             {L"X", r.left}, {L"Y", r.top}, {L"Width", dip(width(r))}, {L"Height", baseHeight}})
        WritePrivateProfileStringW(L"Window", pair.first, std::to_wstring(pair.second).c_str(),
                                   iniFile.c_str());
}
void balanced(RECT *r, WPARAM edge) {
    RECT area = workArea(*r);
    int drawer = expanded ? height(frame()) - px(baseHeight) : 0;
    double h = dip(height(*r) - drawer), w = dip(width(*r));
    int maxW = px(int(382 - 172 * std::clamp((284 - h) / 144., 0., 1.))),
        maxH = px(int(366 - 210 * std::clamp((250 - w) / 70., 0., 1.))) + drawer;
    int targetW = std::clamp(width(*r), px(180), std::max(px(180), maxW)),
        targetH = std::clamp(height(*r), px(140) + drawer, std::max(px(140) + drawer, maxH));
    if (edge == WMSZ_LEFT || edge == WMSZ_TOPLEFT || edge == WMSZ_BOTTOMLEFT)
        r->left = r->right - targetW;
    else
        r->right = r->left + targetW;
    if (edge == WMSZ_TOP || edge == WMSZ_TOPLEFT || edge == WMSZ_TOPRIGHT)
        r->top = r->bottom - targetH;
    else
        r->bottom = r->top + targetH;
    *r = constrain(*r, area);
}
LRESULT CALLBACK windowProc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == taskbarCreated && m) {
        updateTray(true);
        return 0;
    }
    switch (m) {
    case WM_NCCALCSIZE:
        return 0;
    case WM_NCPAINT:
        clearGlassFrame(h);
        return 0;
    case WM_NCACTIVATE:
        return DefWindowProcW(h, m, w, -1);
    case WM_ERASEBKGND: {
        RECT r;
        GetClientRect(h, &r);
        FillRect((HDC)w, &r, (HBRUSH)GetStockObject(BLACK_BRUSH));
        clearGlassFrame(h);
        return 1;
    }
    case WM_SHOWWINDOW:
        if (!w) guestGlass.hide();
        break;
    case WM_WINDOWPOSCHANGED: {
        auto result = DefWindowProcW(h,m,w,l);
        syncGlass();
        return result;
    }
    case WM_SIZE:
        roundVirtualWindow(h, LOWORD(l), HIWORD(l));
        clearGlassFrame(h);
        sizeWeb();
        return 0;
    case WM_MOVE:
        if (controller)
            controller->NotifyParentWindowPositionChanged();
        return 0;
    case WM_MOVING: {
        auto r = (RECT *)l;
        *r = constrain(*r, workArea(*r));
        return TRUE;
    }
    case WM_SIZING:
        if (!transition)
            balanced((RECT *)l, w);
        return TRUE;
    case WM_EXITSIZEMOVE:
        if (initialized)
            writePosition();
        return 0;
    case WM_GETMINMAXINFO: {
        if (windowHandle && !transition) {
            auto i = (MINMAXINFO *)l;
            i->ptMinTrackSize = {px(180), px(140)};
            i->ptMaxTrackSize = {px(382), px(expanded ? 706 : 366)};
        }
        return 0;
    }
    case WM_DPICHANGED: {
        auto r = *(RECT *)l;
        place(constrain(r, workArea(r)));
        sizeWeb();
        return 0;
    }
    case MM_MCINOTIFY:
        if (w == MCI_NOTIFY_SUCCESSFUL && previewingSound && (MCIDEVICEID)l == mciGetDeviceIDW(L"IntervalSound"))
            stopPreview();
        return 0;
    case WM_DISPLAYCHANGE:
        if (IsWindowVisible(h) && !transition)
            place(constrain(frame(), workArea(frame())));
        else
            savedFrame = constrain(savedFrame, workArea(savedFrame));
        return 0;
    case WM_POWERBROADCAST:
        if (w == PBT_APMRESUMEAUTOMATIC)
            send(L"due");
        return TRUE;
    case WM_SETTINGCHANGE:
        updateTray();
        return 0;
    case WM_CLOSE:
        showPanel(false);
        return 0;
    case WM_APP + 2:
        showPanel(true);
        return 0;
    case trayEvent:
        if (l == WM_LBUTTONUP)
            togglePanel();
        else if (l == WM_RBUTTONUP || l == WM_CONTEXTMENU)
            contextMenu();
        return 0;
    case WM_TIMER:
        if (w == 4) {
            if (deadlineMs > 0 && !IsWindowVisible(h)) {
                auto n = std::max<long long>(0, (deadlineMs - (long long)wallMilliseconds() + 999) / 1000);
                auto pos = caption.find(L"  ");
                if (pos != wstring::npos) {
                    wchar_t digits[32];
                    swprintf(digits, 32, L"%lld:%02lld", n / 60, n % 60);
                    wstring next = wstring(digits) + caption.substr(pos);
                    if (next != caption) {
                        caption = next;
                        updateTray();
                    }
                }
            }
        } else if (w == wakeTimer) {
            KillTimer(h, wakeTimer);
            send(L"due");
        } else if (w == drawerTimer) {
            DWORD start = (DWORD)(UINT_PTR)GetPropW(h, L"DrawerStart");
            double k = std::min(1., (GetTickCount() - start) / 160.);
            place(blend(drawerFrom, drawerTo, 1 - std::pow(1 - k, 3)));
            if (k >= 1) {
                KillTimer(h, drawerTimer);
                RemovePropW(h, L"DrawerAnimation");
                RemovePropW(h, L"DrawerStart");
                sizeWeb();
            }
        } else if (w == transitionTimer) {
            double k = std::min(1., (GetTickCount64() - began) / 220.), p = transition > 0 ? 1 - k : k;
            double t = p * p * (3 - 2 * p);
            if (trayAnimation.available())
                trayAnimation.draw(savedFrame, destination, p);
            else
                place(blend(savedFrame, destination, t));
            if (k >= 1) {
                bool hide = transition < 0;
                KillTimer(h, transitionTimer);
                if (hide)
                    ShowWindow(h, SW_HIDE);
                place(savedFrame);
                transition = 0;
                if (!hide) {
                    ShowWindow(h, SW_SHOWNOACTIVATE);
                    SetForegroundWindow(h);
                    send(L"due");
                }
                syncGlass();
                trayAnimation.hide();
                sizeWeb();
            }
        }
        return 0;
    case WM_NCHITTEST: {
        if (!windowHandle)
            return HTCLIENT;
        RECT r = frame();
        int x = GET_X_LPARAM(l), y = GET_Y_LPARAM(l), b = px(5);
        bool left = x < r.left + b, right = x >= r.right - b, top = y < r.top + b, bottom = y >= r.bottom - b;
        if (top)
            return left ? HTTOPLEFT : right ? HTTOPRIGHT : HTTOP;
        if (bottom)
            return left ? HTBOTTOMLEFT : right ? HTBOTTOMRIGHT : HTBOTTOM;
        if (left)
            return HTLEFT;
        if (right)
            return HTRIGHT;
        return HTCLIENT;
    }
    case WM_DESTROY:
        guestGlass.close();
        Shell_NotifyIconW(NIM_DELETE, &tray);
        Shell_NotifyIconW(NIM_DELETE, &countdown);
        if (timeIcon)
            DestroyIcon(timeIcon);
        if (controller)
            controller->Close();
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(h, m, w, l);
}
int WINAPI wWinMain(HINSTANCE inst, HINSTANCE, LPWSTR, int) {
    auto mutex = CreateMutexW(nullptr, FALSE, L"Local\\Interval.Timer.1");
    if (!mutex)
        return 1;
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        HWND old = FindWindowW(L"IntervalTimerWindow", nullptr);
        if (old)
            PostMessageW(old, WM_APP + 2, 0, 0);
        CloseHandle(mutex);
        return 0;
    }
    Gdiplus::GdiplusStartupInput startup;
    ULONG_PTR gdip = 0;
    Gdiplus::GdiplusStartup(&gdip, &startup, nullptr);
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    instance = inst;
    wchar_t path[MAX_PATH], local[MAX_PATH];
    GetModuleFileNameW(nullptr, path, MAX_PATH);
    appDir = path;
    appDir.resize(appDir.find_last_of(L"\\"));
    SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr, 0, local);
    dataDir = wstring(local) + L"\\Interval";
    CreateDirectoryW(dataDir.c_str(), nullptr);
    stateFile = dataDir + L"\\session.json";
    iniFile = dataDir + L"\\window.ini";
    brandIcon = LoadIconW(inst, MAKEINTRESOURCEW(1));
    WNDCLASSW cls{};
    cls.hInstance = inst;
    cls.lpfnWndProc = windowProc;
    cls.lpszClassName = L"IntervalTimerWindow";
    cls.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    cls.hIcon = brandIcon;
    RegisterClassW(&cls);
    windowHandle = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST, cls.lpszClassName, L"StudyTimer",
                                   WS_POPUP | WS_THICKFRAME | WS_CLIPCHILDREN, 0, 0, 267, 366, nullptr,
                                   nullptr, inst, nullptr);
    if (!windowHandle)
        return 2;
    taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    RECT area = workArea(frame());
    int w = px(std::clamp<int>(GetPrivateProfileIntW(L"Window", L"Width", 267, iniFile.c_str()), 180, 382));
    baseHeight = std::clamp<int>(GetPrivateProfileIntW(L"Window", L"Height", 366, iniFile.c_str()), 140, 366);
    int x = GetPrivateProfileIntW(L"Window", L"X", area.right - w - px(20), iniFile.c_str()),
        y = GetPrivateProfileIntW(L"Window", L"Y", area.top + px(20), iniFile.c_str());
    RECT first{x, y, x + w, y + px(baseHeight)};
    savedFrame = constrain(first, workArea(first));
    place(savedFrame);
    appearance();
    updateTray(true);
    ShowWindow(windowHandle, SW_SHOWNORMAL);
    createWeb();
    CoCreateInstance(CLSID_VirtualDesktopManager, nullptr, CLSCTX_INPROC_SERVER, IID_IVirtualDesktopManager,
                     (void **)&desktops);
    auto hook = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, nullptr, followDesktop, 0,
                                0, WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS);
    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    if (hook)
        UnhookWinEvent(hook);
    if (desktops)
        desktops->Release();
    if (web)
        web->Release();
    if (controller)
        controller->Release();
    trayAnimation.close();
    Gdiplus::GdiplusShutdown(gdip);
    CloseHandle(mutex);
    CoUninitialize();
    return 0;
}
