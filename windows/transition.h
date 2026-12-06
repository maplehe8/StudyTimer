#pragma once
#include <gdiplus.h>
#include <memory>

class TrayTransition {
    HWND overlay = nullptr;
    std::unique_ptr<Gdiplus::Bitmap> image;
    unsigned long long generation = 0;

  public:
    unsigned long long invalidate() { return ++generation; }
    bool current(unsigned long long request) const { return request == generation; }
    bool available() const { return image && image->GetLastStatus() == Gdiplus::Ok; }
    void capture(IStream *stream, bool dark) {
        LARGE_INTEGER zero{};
        stream->Seek(zero, STREAM_SEEK_SET, nullptr);
        Gdiplus::Bitmap original(stream);
        if (original.GetLastStatus() != Gdiplus::Ok || !original.GetWidth() || !original.GetHeight())
            return;
        auto copy = std::make_unique<Gdiplus::Bitmap>(original.GetWidth(), original.GetHeight(),
                                                      PixelFormat32bppPARGB);
        Gdiplus::Graphics graphics(copy.get());
        graphics.Clear(Gdiplus::Color::Transparent);
        Gdiplus::GraphicsPath outline;
        float w = (float)original.GetWidth(), h = (float)original.GetHeight();
        float r = std::min({18.f, w, h});
        outline.AddArc(0.f, 0.f, r, r, 180.f, 90.f);
        outline.AddArc(w - r, 0.f, r, r, 270.f, 90.f);
        outline.AddArc(w - r, h - r, r, r, 0.f, 90.f);
        outline.AddArc(0.f, h - r, r, r, 90.f, 90.f);
        outline.CloseFigure();
        graphics.SetClip(&outline);
        graphics.Clear(dark ? Gdiplus::Color(255, 53, 52, 54) : Gdiplus::Color(255, 243, 244, 245));
        graphics.DrawImage(&original, 0, 0, (int)w, (int)h);
        image = std::move(copy);
    }
    void hide() {
        if (overlay)
            ShowWindow(overlay, SW_HIDE);
    }
    void close() {
        if (overlay)
            DestroyWindow(overlay);
        overlay = nullptr;
        image.reset();
    }
    void draw(const RECT &source, const RECT &tray, double time) {
        if (!available())
            return;
        if (!overlay)
            overlay = CreateWindowExW(
                WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_TOPMOST,
                L"STATIC", L"", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
        if (!overlay)
            return;
        double w = source.right - source.left, h = source.bottom - source.top,
               cx = (source.left + source.right) * .5;
        double tx = (tray.left + tray.right) * .5, ty = (tray.top + tray.bottom) * .5;
        struct Row {
            double x, y, w;
        };
        constexpr int strips = 64;
        Row rows[strips + 1];
        double x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
        for (int i = 0; i <= strips; i++) {
            double v = double(i) / strips, proximity = ty >= source.top + h / 2 ? v : 1 - v;
            double k = std::clamp(time + .21 * std::sin(3.14159265 * time) * (proximity * 2 - 1), 0., 1.);
            k = k * k * (3 - 2 * k);
            double ww = w + (4 - w) * k;
            rows[i] = {cx + (tx - cx) * k - ww / 2,
                       source.top + v * h + (ty + 3 * (v - .5) - source.top - v * h) * k, ww};
            x0 = std::min(x0, rows[i].x);
            x1 = std::max(x1, rows[i].x + ww);
            y0 = std::min(y0, rows[i].y);
            y1 = std::max(y1, rows[i].y);
        }
        POINT location{(LONG)std::floor(x0), (LONG)std::floor(y0)};
        SIZE size{(LONG)std::ceil(x1) - location.x + 1, (LONG)std::ceil(y1) - location.y + 1};
        HDC dc = CreateCompatibleDC(nullptr);
        BITMAPINFO info{};
        info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        info.bmiHeader.biWidth = size.cx;
        info.bmiHeader.biHeight = -size.cy;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        void *pixels = nullptr;
        HBITMAP dib = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
        if (!dib) {
            DeleteDC(dc);
            return;
        }
        auto previous = SelectObject(dc, dib);
        ZeroMemory(pixels, size_t(size.cx) * size.cy * 4);
        {
            Gdiplus::Bitmap canvas(size.cx, size.cy, size.cx * 4, PixelFormat32bppPARGB, (BYTE *)pixels);
            Gdiplus::Graphics g(&canvas);
            g.SetInterpolationMode(Gdiplus::InterpolationModeBilinear);
            g.SetCompositingMode(Gdiplus::CompositingModeSourceCopy);
            for (int i = 0; i < strips; i++) {
                auto a = rows[i], b = rows[i + 1];
                if (b.y <= a.y)
                    continue;
                Gdiplus::PointF corners[] = {{(float)(a.x - location.x), (float)(a.y - location.y)},
                                             {(float)(a.x + a.w - location.x), (float)(a.y - location.y)},
                                             {(float)(b.x - location.x), (float)(b.y - location.y + .6)}};
                float bar = image->GetHeight() / (float)strips;
                g.DrawImage(image.get(), corners, 3, 0, i * bar, (float)image->GetWidth(), bar,
                            Gdiplus::UnitPixel);
            }
        }
        BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        POINT origin{0, 0};
        UpdateLayeredWindow(overlay, nullptr, &location, &size, dc, &origin, 0, &blend, ULW_ALPHA);
        ShowWindow(overlay, SW_SHOWNOACTIVATE);
        SelectObject(dc, previous);
        DeleteObject(dib);
        DeleteDC(dc);
    }
};
