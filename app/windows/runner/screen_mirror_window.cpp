#include "screen_mirror_window.h"

#include <dwmapi.h>
#include <shlwapi.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>

#pragma comment(lib, "windowscodecs.lib")
#pragma comment(lib, "shlwapi.lib")

namespace {
constexpr wchar_t kMirrorClassName[] = L"LocoShareScreenMirrorWindow";
constexpr int kToolbarHeight = 50;
constexpr int kNavBarHeight = 48;

bool g_mirror_font_loaded = false;
std::wstring g_mirror_font_family = L"Segoe UI";

COLORREF AdjustCol(COLORREF c, int delta) {
  const int r = std::clamp(static_cast<int>(GetRValue(c)) + delta, 0, 255);
  const int g = std::clamp(static_cast<int>(GetGValue(c)) + delta, 0, 255);
  const int b = std::clamp(static_cast<int>(GetBValue(c)) + delta, 0, 255);
  return RGB(r, g, b);
}

COLORREF IdealOnCol(COLORREF bg) {
  const double luma =
      0.299 * GetRValue(bg) + 0.587 * GetGValue(bg) + 0.114 * GetBValue(bg);
  return luma > 165 ? RGB(23, 23, 23) : RGB(255, 255, 255);
}

std::string WideToUtf8Local(const std::wstring& w) {
  if (w.empty()) return {};
  int len = ::WideCharToMultiByte(CP_UTF8, 0, w.c_str(),
                                  static_cast<int>(w.size()), nullptr, 0,
                                  nullptr, nullptr);
  if (len <= 0) return {};
  std::string out(len, 0);
  ::WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()),
                        out.data(), len, nullptr, nullptr);
  return out;
}
}  // namespace

ScreenMirrorWindow::ScreenMirrorWindow() { LoadCalSansOnce(); }

ScreenMirrorWindow::~ScreenMirrorWindow() {
  Close();
  if (wic_factory_) {
    wic_factory_->Release();
    wic_factory_ = nullptr;
  }
}

void ScreenMirrorWindow::LoadCalSansOnce() {
  if (g_mirror_font_loaded) return;
  wchar_t exe_path[MAX_PATH] = {};
  if (!::GetModuleFileNameW(nullptr, exe_path, MAX_PATH)) return;
  std::wstring dir(exe_path);
  const auto slash = dir.find_last_of(L"\\/");
  if (slash != std::wstring::npos) dir = dir.substr(0, slash);
  const std::wstring font_path =
      dir + L"\\data\\flutter_assets\\assets\\fonts\\CalSans-Regular.ttf";
  if (::AddFontResourceExW(font_path.c_str(), FR_PRIVATE, nullptr) > 0) {
    g_mirror_font_family = L"Cal Sans";
  }
  g_mirror_font_loaded = true;
}

void ScreenMirrorWindow::EnsureWindowClass() {
  if (class_registered_) return;
  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.style = CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = ScreenMirrorWindow::WndProc;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  wc.hbrBackground = reinterpret_cast<HBRUSH>(::GetStockObject(BLACK_BRUSH));
  wc.lpszClassName = kMirrorClassName;
  ::RegisterClassExW(&wc);
  class_registered_ = true;
}

void ScreenMirrorWindow::EnsureWicFactory() {
  if (wic_factory_) return;
  ::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                     IID_PPV_ARGS(&wic_factory_));
}

bool ScreenMirrorWindow::Open(const std::wstring& title, bool is_android,
                              const Theme& theme) {
  EnsureWindowClass();
  EnsureWicFactory();

  title_ = title;
  is_android_ = is_android;
  theme_ = theme;
  remote_enabled_ = true;
  always_on_top_ = false;
  closing_silently_ = false;
  has_seen_orientation_ = false;
  last_landscape_ = false;
  last_aspect_ = 0.0;
  phone_locked_ = false;
  hover_hit_ = Hit::None;
  press_hit_ = Hit::None;
  frame_bgra_.clear();
  frame_w_ = 0;
  frame_h_ = 0;
  fps_frames_ = 0;
  current_fps_ = 0;
  fps_window_start_ = ::GetTickCount64();

  const int init_w = is_android ? 440 : 1120;
  const int init_h = is_android ? 860 : 700;
  RECT work = {};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  const int max_h = work.bottom - work.top - 40;
  const int final_h = std::min(init_h, max_h);
  const int x = work.left + ((work.right - work.left) - init_w) / 2;
  const int y = work.top + ((work.bottom - work.top) - final_h) / 2;

  std::wstring win_title = L"LocoShare Mirror \u2022 " + title_;
  if (hwnd_ && ::IsWindow(hwnd_)) {
    ::SetWindowTextW(hwnd_, win_title.c_str());
    ::ShowWindow(hwnd_, SW_RESTORE);
    ::SetForegroundWindow(hwnd_);
    ::InvalidateRect(hwnd_, nullptr, FALSE);
    return true;
  }

  hwnd_ = ::CreateWindowExW(
      WS_EX_APPWINDOW, kMirrorClassName, win_title.c_str(),
      WS_OVERLAPPEDWINDOW | WS_VISIBLE, x, y, init_w, final_h, nullptr, nullptr,
      ::GetModuleHandleW(nullptr), this);
  if (!hwnd_) return false;

  BOOL dark_bar = theme_.is_dark ? TRUE : FALSE;
  ::DwmSetWindowAttribute(hwnd_, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */,
                          &dark_bar, sizeof(dark_bar));
  ::ShowWindow(hwnd_, SW_SHOW);
  ::SetForegroundWindow(hwnd_);
  return true;
}

void ScreenMirrorWindow::Close() {
  if (!hwnd_) return;
  closing_silently_ = true;
  HWND h = hwnd_;
  hwnd_ = nullptr;
  ::DestroyWindow(h);
  closing_silently_ = false;
}

bool ScreenMirrorWindow::DecodeJpegToBgra(const uint8_t* data, size_t size) {
  EnsureWicFactory();
  if (!wic_factory_ || !data || size == 0) return false;

  IStream* stream = ::SHCreateMemStream(data, static_cast<UINT>(size));
  if (!stream) return false;

  IWICBitmapDecoder* decoder = nullptr;
  HRESULT hr = wic_factory_->CreateDecoderFromStream(
      stream, nullptr, WICDecodeMetadataCacheOnLoad, &decoder);
  if (FAILED(hr) || !decoder) {
    stream->Release();
    return false;
  }

  IWICBitmapFrameDecode* frame = nullptr;
  hr = decoder->GetFrame(0, &frame);
  if (FAILED(hr) || !frame) {
    decoder->Release();
    stream->Release();
    return false;
  }

  UINT w = 0, h = 0;
  frame->GetSize(&w, &h);
  if (w == 0 || h == 0 || w > 4096 || h > 4096) {
    frame->Release();
    decoder->Release();
    stream->Release();
    return false;
  }

  IWICFormatConverter* conv = nullptr;
  hr = wic_factory_->CreateFormatConverter(&conv);
  if (FAILED(hr) || !conv) {
    frame->Release();
    decoder->Release();
    stream->Release();
    return false;
  }

  hr = conv->Initialize(frame, GUID_WICPixelFormat32bppBGRA,
                        WICBitmapDitherTypeNone, nullptr, 0.0,
                        WICBitmapPaletteTypeCustom);
  if (SUCCEEDED(hr)) {
    const UINT stride = w * 4;
    frame_bgra_.resize(static_cast<size_t>(stride) * h);
    hr = conv->CopyPixels(nullptr, stride,
                          static_cast<UINT>(frame_bgra_.size()),
                          frame_bgra_.data());
    if (SUCCEEDED(hr)) {
      frame_w_ = static_cast<int>(w);
      frame_h_ = static_cast<int>(h);
    }
  }

  conv->Release();
  frame->Release();
  decoder->Release();
  stream->Release();
  return SUCCEEDED(hr);
}

void ScreenMirrorWindow::MaybeAutoRotateWindow() {
  if (!hwnd_ || !is_android_ || frame_w_ <= 0 || frame_h_ <= 0) return;

  const bool is_landscape = frame_w_ > frame_h_;
  const double aspect = static_cast<double>(frame_w_) / frame_h_;
  const bool orient_changed = !has_seen_orientation_ || (is_landscape != last_landscape_);
  const bool aspect_changed =
      last_aspect_ > 0.0 && std::fabs(aspect - last_aspect_) > 0.22;
  if (!orient_changed && !aspect_changed) return;

  has_seen_orientation_ = true;
  last_landscape_ = is_landscape;
  last_aspect_ = aspect;

  // BUG-004: Always refresh canvas even if zoomed; otherwise snap window dimensions to match orientation.
  if (::IsZoomed(hwnd_)) {
    ::InvalidateRect(hwnd_, nullptr, TRUE);
    return;
  }

  // Compute crisp window dimensions matching the actual frame aspect ratio
  const int chrome_h = kToolbarHeight + kNavBarHeight;
  RECT wr = {};
  ::GetWindowRect(hwnd_, &wr);
  RECT cr = {};
  ::GetClientRect(hwnd_, &cr);
  const int border_w = (wr.right - wr.left) - (cr.right - cr.left);
  const int border_h = (wr.bottom - wr.top) - (cr.bottom - cr.top);
  const int center_x = (wr.left + wr.right) / 2;
  const int center_y = (wr.top + wr.bottom) / 2;

  MONITORINFO mi = {sizeof(mi)};
  HMONITOR mon = ::MonitorFromWindow(hwnd_, MONITOR_DEFAULTTONEAREST);
  ::GetMonitorInfoW(mon, &mi);
  const RECT work = mi.rcWork;
  const int max_w = (work.right - work.left) - 48;
  const int max_h = (work.bottom - work.top) - 48;

  int client_w = 0;
  int client_h = 0;
  if (is_landscape) {
    client_w = std::min(1080, max_w - border_w);
    client_h = static_cast<int>(std::round(client_w / aspect)) + chrome_h;
    if (client_h + border_h > max_h) {
      client_h = max_h - border_h;
      client_w = static_cast<int>(std::round((client_h - chrome_h) * aspect));
    }
  } else {
    client_h = std::min(820, max_h - border_h);
    client_w = static_cast<int>(std::round((client_h - chrome_h) * aspect));
    if (client_w < 360) {
      client_w = 360;
      client_h = static_cast<int>(std::round(client_w / aspect)) + chrome_h;
    }
  }

  const int total_w = std::clamp(client_w + border_w, 340, max_w);
  const int total_h = std::clamp(client_h + border_h, 280, max_h);
  int nx = center_x - total_w / 2;
  int ny = center_y - total_h / 2;
  nx = std::clamp(nx, static_cast<int>(work.left + 8),
                  static_cast<int>(work.right - total_w - 8));
  ny = std::clamp(ny, static_cast<int>(work.top + 8),
                  static_cast<int>(work.bottom - total_h - 8));

  ::SetWindowPos(hwnd_, nullptr, nx, ny, total_w, total_h,
                 SWP_NOZORDER | SWP_NOACTIVATE);
  ::RedrawWindow(hwnd_, nullptr, nullptr, RDW_INVALIDATE | RDW_UPDATENOW);
}

void ScreenMirrorWindow::SetLocked(bool locked) {
  phone_locked_ = locked;
  if (hwnd_ && ::IsWindow(hwnd_)) {
    ::InvalidateRect(hwnd_, nullptr, FALSE);
  }
}

void ScreenMirrorWindow::UpdateFrameJpeg(const uint8_t* data, size_t size) {
  if (!hwnd_ || !::IsWindow(hwnd_)) return;
  if (!DecodeJpegToBgra(data, size)) return;
  phone_locked_ = false;

  MaybeAutoRotateWindow();

  fps_frames_++;
  const ULONGLONG now = ::GetTickCount64();
  if (now - fps_window_start_ >= 1000) {
    current_fps_ = fps_frames_;
    fps_frames_ = 0;
    fps_window_start_ = now;
  }
  ::InvalidateRect(hwnd_, nullptr, FALSE);
}

void ScreenMirrorWindow::LayoutBars(int w, int h) {
  // Responsive compact pills on narrow portrait windows so title & FPS never overlap!
  const bool compact = w < 520;
  const int stop_w = compact ? 54 : 74;
  const int top_w = compact ? 58 : 76;
  const int rem_w = compact ? 74 : 104;
  const int gap = compact ? 6 : 8;
  const int y1 = 9;
  const int y2 = kToolbarHeight - 9;

  rc_stop_ = {w - 12 - stop_w, y1, w - 12, y2};
  rc_top_ = {rc_stop_.left - gap - top_w, y1, rc_stop_.left - gap, y2};
  rc_remote_ = {rc_top_.left - gap - rem_w, y1, rc_top_.left - gap, y2};

  if (is_android_) {
    const int nb_top = h - kNavBarHeight;
    const int btn_w = std::min(120, std::max(72, w / 4));
    const int cx = w / 2;
    // Standard Android order (left to right): Recents - Home - Back
    rc_nav_home_ = {cx - btn_w / 2, nb_top + 6, cx + btn_w / 2, h - 6};
    rc_nav_recents_ = {rc_nav_home_.left - btn_w - 8, nb_top + 6,
                       rc_nav_home_.left - 8, h - 6};
    rc_nav_back_ = {rc_nav_home_.right + 8, nb_top + 6,
                    rc_nav_home_.right + 8 + btn_w, h - 6};
  } else {
    rc_nav_back_ = {};
    rc_nav_home_ = {};
    rc_nav_recents_ = {};
  }
}

ScreenMirrorWindow::Hit ScreenMirrorWindow::HitBars(int x, int y) const {
  POINT pt = {x, y};
  if (y <= kToolbarHeight) {
    if (::PtInRect(&rc_stop_, pt)) return Hit::StopBtn;
    if (::PtInRect(&rc_top_, pt)) return Hit::TopMostToggle;
    if (::PtInRect(&rc_remote_, pt)) return Hit::RemoteToggle;
    return Hit::None;
  }
  if (is_android_) {
    if (::PtInRect(&rc_nav_back_, pt)) return Hit::NavBack;
    if (::PtInRect(&rc_nav_home_, pt)) return Hit::NavHome;
    if (::PtInRect(&rc_nav_recents_, pt)) return Hit::NavRecents;
  }
  return Hit::None;
}

bool ScreenMirrorWindow::MapToImageRect(int x, int y, double* nx, double* ny,
                                        bool clamp_inside) const {
  if (rc_image_.right <= rc_image_.left || rc_image_.bottom <= rc_image_.top) {
    return false;
  }
  POINT pt = {x, y};
  if (!clamp_inside && !::PtInRect(&rc_image_, pt)) return false;
  double u = static_cast<double>(x - rc_image_.left) /
             (rc_image_.right - rc_image_.left);
  double v = static_cast<double>(y - rc_image_.top) /
             (rc_image_.bottom - rc_image_.top);
  *nx = std::clamp(u, 0.0, 1.0);
  *ny = std::clamp(v, 0.0, 1.0);
  return true;
}

void ScreenMirrorWindow::Paint(HDC hdc) {
  RECT rc = {};
  ::GetClientRect(hwnd_, &rc);
  const int w = rc.right - rc.left;
  const int h = rc.bottom - rc.top;
  if (w <= 0 || h <= 0) return;

  LayoutBars(w, h);
  const int bottom_bar_h = is_android_ ? kNavBarHeight : 0;

  HDC mem = ::CreateCompatibleDC(hdc);
  HBITMAP bmp = ::CreateCompatibleBitmap(hdc, w, h);
  HGDIOBJ old_bmp = ::SelectObject(mem, bmp);

  // Canvas behind mirrored video
  HBRUSH bg_br = ::CreateSolidBrush(theme_.is_dark ? RGB(7, 9, 13) : RGB(22, 24, 30));
  ::FillRect(mem, &rc, bg_br);
  ::DeleteObject(bg_br);

  // Top themed toolbar matching active LocoShare preset
  RECT bar = {0, 0, w, kToolbarHeight};
  HBRUSH bar_br = ::CreateSolidBrush(theme_.card);
  ::FillRect(mem, &bar, bar_br);
  ::DeleteObject(bar_br);
  HPEN sep_pen = ::CreatePen(PS_SOLID, 1, theme_.border);
  HGDIOBJ old_pen = ::SelectObject(mem, sep_pen);
  ::MoveToEx(mem, 0, kToolbarHeight - 1, nullptr);
  ::LineTo(mem, w, kToolbarHeight - 1);

  ::SetBkMode(mem, TRANSPARENT);
  HFONT f_ui = ::CreateFontW(-14, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                             DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                             CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                             DEFAULT_PITCH, g_mirror_font_family.c_str());
  HFONT f_sm = ::CreateFontW(-12, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                             DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                             CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                             DEFAULT_PITCH, g_mirror_font_family.c_str());

  // Live green dot next to device title
  HPEN null_pen = ::CreatePen(PS_NULL, 0, 0);
  ::SelectObject(mem, null_pen);
  HBRUSH dot_br = ::CreateSolidBrush(current_fps_ > 0 ? RGB(34, 197, 94) : theme_.sub_text);
  HGDIOBJ old_br = ::SelectObject(mem, dot_br);
  ::Ellipse(mem, 14, kToolbarHeight / 2 - 4, 22, kToolbarHeight / 2 + 4);
  ::SelectObject(mem, old_br);
  ::DeleteObject(dot_br);

  HGDIOBJ old_f = ::SelectObject(mem, f_ui);
  ::SetTextColor(mem, theme_.text);
  std::wstring status = title_;
  if (current_fps_ > 0) status += L"  \u2022  " + std::to_wstring(current_fps_) + L" FPS";
  RECT r_lbl = {28, 0, std::max(80, static_cast<int>(rc_remote_.left) - 10), kToolbarHeight - 1};
  ::DrawTextW(mem, status.c_str(), -1, &r_lbl,
              DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);

  auto draw_pill = [&](const RECT& r, COLORREF base_fill, COLORREF fg,
                       const wchar_t* text, Hit hit_id, bool outline) {
    const bool hovered = (hover_hit_ == hit_id);
    const bool pressed = (press_hit_ == hit_id);
    COLORREF fill = base_fill;
    if (pressed) {
      fill = AdjustCol(base_fill, -24);
    } else if (hovered) {
      fill = AdjustCol(base_fill, theme_.is_dark ? 18 : -14);
    }
    RECT rr = r;
    if (pressed) {
      rr.top += 1;
      rr.bottom += 1;
    }
    HPEN p = outline ? ::CreatePen(PS_SOLID, 1, theme_.border)
                     : ::CreatePen(PS_NULL, 0, 0);
    HGDIOBJ op = ::SelectObject(mem, p);
    HBRUSH br = ::CreateSolidBrush(fill);
    HGDIOBJ ob = ::SelectObject(mem, br);
    ::RoundRect(mem, rr.left, rr.top, rr.right, rr.bottom, 16, 16);
    ::SelectObject(mem, ob);
    ::DeleteObject(br);
    ::SelectObject(mem, op);
    ::DeleteObject(p);

    ::SelectObject(mem, f_sm);
    ::SetTextColor(mem, fg);
    RECT rt = {rr.left, rr.top - 1, rr.right, rr.bottom - 1};
    ::DrawTextW(mem, text, -1, &rt,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
  };

  const bool compact = w < 520;
  const COLORREF soft_fill = AdjustCol(theme_.card, theme_.is_dark ? 14 : -10);
  draw_pill(rc_remote_, remote_enabled_ ? theme_.accent : soft_fill,
            remote_enabled_ ? IdealOnCol(theme_.accent) : theme_.text,
            remote_enabled_
                ? (compact ? L"Control" : L"Control ON")
                : (compact ? L"View" : L"View Only"),
            Hit::RemoteToggle, !remote_enabled_);
  draw_pill(rc_top_, always_on_top_ ? theme_.accent : soft_fill,
            always_on_top_ ? IdealOnCol(theme_.accent) : theme_.text,
            always_on_top_
                ? (compact ? L"Pinned" : L"Pinned")
                : (compact ? L"Pin" : L"Pin Top"),
            Hit::TopMostToggle, !always_on_top_);
  draw_pill(rc_stop_, RGB(217, 48, 37), RGB(255, 255, 255), L"Stop",
            Hit::StopBtn, false);

  // Live mirrored frame scaled crisply with preserved aspect ratio (or Phone Locked overlay)
  const int area_y = kToolbarHeight;
  const int area_h = h - area_y - bottom_bar_h;
  if (phone_locked_) {
    rc_image_ = {};
    const int cw = std::min(w - 40, 300);
    const int ch = 160;
    const int cx = (w - cw) / 2;
    const int cy = area_y + (area_h - ch) / 2;
    HPEN cpen = ::CreatePen(PS_SOLID, 1, theme_.border);
    HBRUSH cbr = ::CreateSolidBrush(theme_.card);
    HGDIOBJ op = ::SelectObject(mem, cpen);
    HGDIOBJ ob = ::SelectObject(mem, cbr);
    ::RoundRect(mem, cx, cy, cx + cw, cy + ch, 24, 24);
    ::SelectObject(mem, ob);
    ::DeleteObject(cbr);
    ::SelectObject(mem, op);
    ::DeleteObject(cpen);

    // Drawn padlock icon
    const int lx = w / 2;
    const int ly = cy + 44;
    HPEN lpen = ::CreatePen(PS_SOLID, 3, theme_.accent);
    HGDIOBJ lop = ::SelectObject(mem, lpen);
    HGDIOBJ lob = ::SelectObject(mem, ::GetStockObject(NULL_BRUSH));
    ::Arc(mem, lx - 11, ly - 18, lx + 11, ly + 4, lx + 11, ly - 7, lx - 11, ly - 7);
    ::RoundRect(mem, lx - 16, ly - 6, lx + 16, ly + 22, 8, 8);
    ::SelectObject(mem, lob);
    ::SelectObject(mem, lop);
    ::DeleteObject(lpen);

    ::SelectObject(mem, f_ui);
    ::SetTextColor(mem, theme_.text);
    RECT r1 = {cx + 12, cy + 78, cx + cw - 12, cy + 108};
    ::DrawTextW(mem, L"Phone Locked", -1, &r1,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    ::SelectObject(mem, f_sm);
    ::SetTextColor(mem, theme_.sub_text);
    RECT r2 = {cx + 16, cy + 108, cx + cw - 16, cy + 142};
    ::DrawTextW(mem, L"Unlock your phone to resume", -1, &r2,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
  } else if (!frame_bgra_.empty() && frame_w_ > 0 && frame_h_ > 0 && area_h > 0) {
    const double sx = static_cast<double>(w) / frame_w_;
    const double sy = static_cast<double>(area_h) / frame_h_;
    const double sc = std::min(sx, sy);
    const int dw = std::max(1, static_cast<int>(std::round(frame_w_ * sc)));
    const int dh = std::max(1, static_cast<int>(std::round(frame_h_ * sc)));
    const int dx = (w - dw) / 2;
    const int dy = area_y + (area_h - dh) / 2;
    rc_image_ = {dx, dy, dx + dw, dy + dh};

    BITMAPINFO bmi = {};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = frame_w_;
    bmi.bmiHeader.biHeight = -frame_h_;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;
    // Use COLORONCOLOR for fast <1ms hardware-friendly GDI stretch (fixes software HALFTONE stall!)
    ::SetStretchBltMode(mem, COLORONCOLOR);
    ::StretchDIBits(mem, dx, dy, dw, dh, 0, 0, frame_w_, frame_h_,
                    frame_bgra_.data(), &bmi, DIB_RGB_COLORS, SRCCOPY);
  } else {
    rc_image_ = {};
    ::SelectObject(mem, f_ui);
    ::SetTextColor(mem, theme_.sub_text);
    RECT r_wait = {0, area_y, w, h - bottom_bar_h};
    ::DrawTextW(mem, L"Waiting for live screen stream...", -1, &r_wait,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
  }

  // Android System Navigation Bar (Back / Home / Recents) at the bottom!
  if (is_android_) {
    const int nb_top = h - kNavBarHeight;
    RECT nbar = {0, nb_top, w, h};
    HBRUSH n_br = ::CreateSolidBrush(theme_.card);
    ::FillRect(mem, &nbar, n_br);
    ::DeleteObject(n_br);
    ::SelectObject(mem, sep_pen);
    ::MoveToEx(mem, 0, nb_top, nullptr);
    ::LineTo(mem, w, nb_top);

    auto draw_nav_btn = [&](const RECT& r, Hit id, int shape) {
      const bool hov = (hover_hit_ == id);
      const bool prs = (press_hit_ == id);
      if (hov || prs) {
        HBRUSH hbr = ::CreateSolidBrush(
            AdjustCol(theme_.card, prs ? (theme_.is_dark ? 28 : -22)
                                       : (theme_.is_dark ? 16 : -12)));
        HPEN np = ::CreatePen(PS_NULL, 0, 0);
        HGDIOBJ op = ::SelectObject(mem, np);
        HGDIOBJ ob = ::SelectObject(mem, hbr);
        ::RoundRect(mem, r.left, r.top, r.right, r.bottom, 16, 16);
        ::SelectObject(mem, ob);
        ::DeleteObject(hbr);
        ::SelectObject(mem, op);
        ::DeleteObject(np);
      }
      const int cx = (r.left + r.right) / 2;
      const int cy = (r.top + r.bottom) / 2;
      const COLORREF icon_col = (hov || prs) ? theme_.accent : theme_.text;
      HPEN ipen = ::CreatePen(PS_SOLID, 2, icon_col);
      HGDIOBJ op = ::SelectObject(mem, ipen);
      HGDIOBJ ob = ::SelectObject(mem, ::GetStockObject(NULL_BRUSH));
      if (shape == 0) {
        // Back triangle
        POINT tri[3] = {{cx + 5, cy - 7}, {cx - 6, cy}, {cx + 5, cy + 7}};
        ::Polygon(mem, tri, 3);
      } else if (shape == 1) {
        // Home circle
        ::Ellipse(mem, cx - 7, cy - 7, cx + 7, cy + 7);
      } else {
        // Recents square
        ::RoundRect(mem, cx - 7, cy - 7, cx + 7, cy + 7, 3, 3);
      }
      ::SelectObject(mem, ob);
      ::SelectObject(mem, op);
      ::DeleteObject(ipen);
    };

    draw_nav_btn(rc_nav_recents_, Hit::NavRecents, 2);
    draw_nav_btn(rc_nav_home_, Hit::NavHome, 1);
    draw_nav_btn(rc_nav_back_, Hit::NavBack, 0);
  }

  ::SelectObject(mem, old_pen);
  ::DeleteObject(sep_pen);
  ::DeleteObject(null_pen);
  ::SelectObject(mem, old_f);
  ::DeleteObject(f_ui);
  ::DeleteObject(f_sm);

  ::BitBlt(hdc, 0, 0, w, h, mem, 0, 0, SRCCOPY);
  ::SelectObject(mem, old_bmp);
  ::DeleteObject(bmp);
  ::DeleteDC(mem);
}

LRESULT CALLBACK ScreenMirrorWindow::WndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                             LPARAM lparam) {
  ScreenMirrorWindow* self = nullptr;
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    self = reinterpret_cast<ScreenMirrorWindow*>(cs->lpCreateParams);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    self->hwnd_ = hwnd;
  } else {
    self = reinterpret_cast<ScreenMirrorWindow*>(
        ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  }

  if (self) {
    switch (msg) {
      case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC hdc = ::BeginPaint(hwnd, &ps);
        self->Paint(hdc);
        ::EndPaint(hwnd, &ps);
        return 0;
      }
      case WM_ERASEBKGND:
        return 1;
      case WM_MOUSEMOVE: {
        if (!self->tracking_mouse_) {
          TRACKMOUSEEVENT tme = {sizeof(tme), TME_LEAVE, hwnd, 0};
          ::TrackMouseEvent(&tme);
          self->tracking_mouse_ = true;
        }
        const int x = GET_X_LPARAM(lparam);
        const int y = GET_Y_LPARAM(lparam);
        const auto hit = self->HitBars(x, y);
        if (hit != self->hover_hit_) {
          self->hover_hit_ = hit;
          ::SetCursor(::LoadCursorW(nullptr, hit == Hit::None ? IDC_ARROW : IDC_HAND));
          ::InvalidateRect(hwnd, nullptr, FALSE);
        }
        // Only forward hover/move events to Windows/PC peers — NEVER flood Android!
        if (self->remote_enabled_ && !self->is_android_ && hit == Hit::None) {
          double nx = 0, ny = 0;
          if (self->MapToImageRect(x, y, &nx, &ny, false) && self->on_input_) {
            self->on_input_("mouse", nx, ny, nx, ny, 0, "move", 0, "");
          }
        }
        return 0;
      }
      case WM_MOUSELEAVE:
        self->tracking_mouse_ = false;
        self->hover_hit_ = Hit::None;
        self->press_hit_ = Hit::None;
        ::InvalidateRect(hwnd, nullptr, FALSE);
        return 0;
      case WM_LBUTTONDOWN: {
        const int x = GET_X_LPARAM(lparam);
        const int y = GET_Y_LPARAM(lparam);
        const auto hit = self->HitBars(x, y);
        if (hit != Hit::None) {
          self->press_hit_ = hit;
          ::SetCapture(hwnd);
          ::InvalidateRect(hwnd, nullptr, FALSE);
          return 0;
        }
        if (self->remote_enabled_) {
          double nx = 0, ny = 0;
          if (self->MapToImageRect(x, y, &nx, &ny, false) && self->on_input_) {
            ::SetCapture(hwnd);
            if (self->is_android_) {
              self->drag_active_ = true;
              self->drag_start_nx_ = nx;
              self->drag_start_ny_ = ny;
              self->drag_start_ms_ = ::GetTickCount64();
            } else {
              self->on_input_("mouse", nx, ny, nx, ny, 0, "down", 0, "");
            }
          }
        }
        return 0;
      }
      case WM_LBUTTONUP: {
        const int x = GET_X_LPARAM(lparam);
        const int y = GET_Y_LPARAM(lparam);
        if (::GetCapture() == hwnd) ::ReleaseCapture();
        const auto pressed = self->press_hit_;
        self->press_hit_ = Hit::None;
        if (pressed != Hit::None) {
          ::InvalidateRect(hwnd, nullptr, FALSE);
          if (pressed == self->HitBars(x, y)) {
            switch (pressed) {
              case Hit::RemoteToggle:
                self->remote_enabled_ = !self->remote_enabled_;
                ::InvalidateRect(hwnd, nullptr, FALSE);
                return 0;
              case Hit::TopMostToggle:
                self->always_on_top_ = !self->always_on_top_;
                ::SetWindowPos(
                    hwnd,
                    self->always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST,
                    0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
                ::InvalidateRect(hwnd, nullptr, FALSE);
                return 0;
              case Hit::StopBtn:
                ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
                return 0;
              case Hit::NavBack:
                if (self->on_input_) self->on_input_("nav", 0, 0, 0, 0, 0, "back", 0, "");
                return 0;
              case Hit::NavHome:
                if (self->on_input_) self->on_input_("nav", 0, 0, 0, 0, 0, "home", 0, "");
                return 0;
              case Hit::NavRecents:
                if (self->on_input_) self->on_input_("nav", 0, 0, 0, 0, 0, "recents", 0, "");
                return 0;
              case Hit::None:
                break;
            }
          }
          return 0;
        }
        if (self->remote_enabled_) {
          double nx = 0, ny = 0;
          if (self->is_android_ && self->drag_active_) {
            self->drag_active_ = false;
            if (self->MapToImageRect(x, y, &nx, &ny, true) && self->on_input_) {
              const int dur = static_cast<int>(std::clamp<ULONGLONG>(
                  ::GetTickCount64() - self->drag_start_ms_, 65, 600));
              self->on_input_("gesture", self->drag_start_nx_,
                              self->drag_start_ny_, nx, ny, dur, "", 0, "");
            }
          } else if (self->MapToImageRect(x, y, &nx, &ny, true) && self->on_input_) {
            self->on_input_("mouse", nx, ny, nx, ny, 0, "up", 0, "");
          }
        }
        return 0;
      }
      case WM_RBUTTONDOWN: {
        const int x = GET_X_LPARAM(lparam);
        const int y = GET_Y_LPARAM(lparam);
        if (self->remote_enabled_ && self->HitBars(x, y) == Hit::None) {
          double nx = 0, ny = 0;
          if (self->MapToImageRect(x, y, &nx, &ny, false) && self->on_input_) {
            self->on_input_("mouse", nx, ny, nx, ny, 0, "rightClick", 0, "");
          }
        }
        return 0;
      }
      case WM_MOUSEWHEEL: {
        if (self->remote_enabled_) {
          POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
          ::ScreenToClient(hwnd, &pt);
          double nx = 0, ny = 0;
          if (self->MapToImageRect(pt.x, pt.y, &nx, &ny, false) && self->on_input_) {
            const short delta = GET_WHEEL_DELTA_WPARAM(wparam);
            self->on_input_("mouse", nx, ny, nx, ny, 0,
                            delta > 0 ? "scrollUp" : "scrollDown", 0, "");
          }
        }
        return 0;
      }
      case WM_CHAR: {
        if (self->remote_enabled_ && self->on_input_ && wparam >= 32) {
          std::wstring ws(1, static_cast<wchar_t>(wparam));
          self->on_input_("key", 0, 0, 0, 0, 0, "", 0, WideToUtf8Local(ws));
        }
        return 0;
      }
      case WM_KEYDOWN: {
        if (self->remote_enabled_ && self->on_input_) {
          if (wparam == VK_BACK || wparam == VK_RETURN || wparam == VK_ESCAPE ||
              wparam == VK_TAB || wparam == VK_HOME) {
            self->on_input_("key", 0, 0, 0, 0, 0, "", static_cast<int>(wparam), "");
          }
        }
        return 0;
      }
      case WM_CLOSE:
        ::DestroyWindow(hwnd);
        return 0;
      case WM_DESTROY:
        self->hwnd_ = nullptr;
        if (!self->closing_silently_ && self->on_close_) {
          self->on_close_();
        }
        return 0;
    }
  }
  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}
