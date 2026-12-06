#pragma once
#include <array>
#include <magnification.h>

// DWM's system backdrop becomes a solid color on display-only adapters.
// Ask the window magnifier for just the panel's backdrop and soften it in memory.
class GuestGlass {
    using Callback = BOOL(CALLBACK *)(HWND, void *, MAGIMAGEHEADER, void *, MAGIMAGEHEADER, RECT, RECT, HRGN);
    using Sample = std::array<unsigned, 3>;
    HMODULE library = nullptr;
    HWND host = nullptr, magnifier = nullptr;
    BOOL(WINAPI *setSource)(HWND, RECT) = nullptr;
    BOOL(WINAPI *uninitialize)() = nullptr;
    RECT last{};
    bool attempted = false;
    bool initialized = false;

    static BOOL CALLBACK soften(HWND, void *input, MAGIMAGEHEADER src, void *output, MAGIMAGEHEADER dst, RECT,
                                RECT, HRGN) {
        if (!input || !output || !src.width || !src.height || src.width != dst.width ||
            src.height != dst.height || src.width > 4096 || src.height > 4096 || src.stride < 4 * src.width ||
            dst.stride < 4 * dst.width || src.cbSize < src.offset + size_t(src.stride) * src.height ||
            dst.cbSize < dst.offset + size_t(dst.stride) * dst.height)
            return FALSE;
        constexpr int cell = 8, radius = 3, taps = 2 * radius + 1;
        const int width = int(src.width), height = int(src.height);
        const int cols = (width + cell - 1) / cell, rows = (height + cell - 1) / cell;
        const auto *pixels = static_cast<const BYTE *>(input) + src.offset;
        std::vector<Sample> grid(cols * rows), scratch(grid.size());
        for (int y = 0; y < rows; ++y) {
            for (int x = 0; x < cols; ++x) {
                Sample sum{};
                unsigned n = 0;
                for (int j = y * cell; j < std::min(height, (y + 1) * cell); j += 2)
                    for (int i = x * cell; i < std::min(width, (x + 1) * cell); i += 2) {
                        const BYTE *v = pixels + j * src.stride + 4 * i;
                        for (int k = 0; k < 3; ++k)
                            sum[k] += v[k];
                        ++n;
                    }
                for (int k = 0; k < 3; ++k)
                    grid[y * cols + x][k] = sum[k] / n;
            }
        }
        for (int axis = 0; axis < 2; ++axis) {
            for (int y = 0; y < rows; ++y)
                for (int x = 0; x < cols; ++x) {
                    Sample sum{};
                    for (int d = -radius; d <= radius; ++d) {
                        const int xx = axis ? x : std::clamp(x + d, 0, cols - 1);
                        const int yy = axis ? std::clamp(y + d, 0, rows - 1) : y;
                        for (int k = 0; k < 3; ++k)
                            sum[k] += grid[yy * cols + xx][k];
                    }
                    for (int k = 0; k < 3; ++k)
                        scratch[y * cols + x][k] = sum[k] / taps;
                }
            grid.swap(scratch);
        }
        for (int y = 0; y < height; ++y) {
            auto *row = static_cast<BYTE *>(output) + dst.offset + y * dst.stride;
            const int sy = std::max(0, y - cell / 2), a = sy / cell;
            const int b = std::min(a + 1, rows - 1), fy = sy % cell;
            for (int x = 0; x < width; ++x) {
                const int sx = std::max(0, x - cell / 2), l = sx / cell;
                const int r = std::min(l + 1, cols - 1), fx = sx % cell;
                for (int k = 0; k < 3; ++k) {
                    const auto upper = grid[a * cols + l][k] * (cell - fx) + grid[a * cols + r][k] * fx;
                    const auto lower = grid[b * cols + l][k] * (cell - fx) + grid[b * cols + r][k] * fx;
                    row[4 * x + k] = BYTE((upper * (cell - fy) + lower * fy) / (cell * cell));
                }
                row[4 * x + 3] = 255;
            }
        }
        return TRUE;
    }
    bool create(HWND panel) {
        attempted = true;
        library = LoadLibraryExW(L"Magnification.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (!library)
            return false;
        auto initialize = reinterpret_cast<BOOL(WINAPI *)()>(GetProcAddress(library, "MagInitialize"));
        uninitialize = reinterpret_cast<decltype(uninitialize)>(GetProcAddress(library, "MagUninitialize"));
        setSource = reinterpret_cast<decltype(setSource)>(GetProcAddress(library, "MagSetWindowSource"));
        auto filter = reinterpret_cast<BOOL(WINAPI *)(HWND, DWORD, int, HWND *)>(
            GetProcAddress(library, "MagSetWindowFilterList"));
        auto setCallback = reinterpret_cast<BOOL(WINAPI *)(HWND, Callback)>(
            GetProcAddress(library, "MagSetImageScalingCallback"));
        if (!initialize || !uninitialize || !setSource || !filter || !setCallback || !initialize())
            return false;
        initialized = true;
        constexpr DWORD ex = WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT;
        host = CreateWindowExW(ex, L"Static", L"", WS_POPUP | WS_CLIPCHILDREN, 0, 0, 1, 1, nullptr, nullptr,
                               GetModuleHandleW(nullptr), nullptr);
        if (host)
            magnifier = CreateWindowExW(0, L"Magnifier", L"", WS_CHILD | WS_VISIBLE, 0, 0, 1, 1, host,
                                        nullptr, GetModuleHandleW(nullptr), nullptr);
        HWND excluded[] = {panel, host};
        if (!magnifier || !filter(magnifier, MW_FILTERMODE_EXCLUDE, 2, excluded) ||
            !setCallback(magnifier, soften)) {
            if (host)
                DestroyWindow(host);
            host = magnifier = nullptr;
            return false;
        }
        return true;
    }

  public:
    void hide() {
        if (host && IsWindowVisible(host)) {
            KillTimer(host, 1);
            ShowWindow(host, SW_HIDE);
        }
    }
    static void CALLBACK refresh(HWND window, UINT, UINT_PTR, DWORD) {
        auto self = reinterpret_cast<GuestGlass *>(GetWindowLongPtrW(window, GWLP_USERDATA));
        if (self && self->magnifier && IsWindowVisible(window)) {
            self->setSource(self->magnifier, self->last);
            InvalidateRect(self->magnifier, nullptr, FALSE);
        }
    }
    void sync(HWND panel, bool visible) {
        if (!visible || !panel || !IsWindowVisible(panel)) {
            hide();
            return;
        }
        if (!host && (attempted || !create(panel)))
            return;
        RECT r{};
        if (!GetWindowRect(panel, &r))
            return;
        const bool moved = !EqualRect(&r, &last), hidden = !IsWindowVisible(host);
        if (!moved && !hidden && GetWindow(panel, GW_HWNDNEXT) == host)
            return;
        const int w = r.right - r.left, h = r.bottom - r.top;
        if (moved || hidden) {
            HRGN region = CreateRectRgn(0, 0, w, h);
            if (GetWindowRgn(panel, region) == ERROR || !SetWindowRgn(host, region, FALSE))
                DeleteObject(region);
            SetWindowPos(magnifier, nullptr, 0, 0, w, h, SWP_NOACTIVATE | SWP_NOZORDER);
            if (!setSource(magnifier, r)) {
                hide();
                return;
            }
        }
        last = r;
        SetWindowPos(host, panel, r.left, r.top, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_NOOWNERZORDER);
        if (hidden) {
            SetWindowLongPtrW(host, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
            SetTimer(host, 1, 150, refresh);
        }
        if (moved || hidden)
            InvalidateRect(magnifier, nullptr, FALSE);
    }
    void moveToDesktop(IVirtualDesktopManager *manager, REFGUID desktop) {
        if (host)
            manager->MoveWindowToDesktop(host, desktop);
    }
    void close() {
        if (host)
            DestroyWindow(host);
        host = magnifier = nullptr;
        if (initialized)
            uninitialize();
        if (library)
            FreeLibrary(library);
        initialized = false;
        library = nullptr;
    }
};
