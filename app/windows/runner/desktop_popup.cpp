#include "desktop_popup.h"

#include <commctrl.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>

#pragma comment(lib, "comctl32.lib")

namespace {
constexpr wchar_t kPopupClassName[] = L"LocoShareDesktopPopup";
constexpr UINT_PTR kDismissTimerId = 4101;
constexpr UINT_PTR kAnimTimerId = 4102;
constexpr UINT_PTR kFeedbackTimerId = 4103;
constexpr int kAnimSteps = 14;  // ~220ms at 16ms
constexpr int kPopupWidth = 392;
constexpr int kMargin = 20;
constexpr int kReplyEditId = 4201;

bool g_font_loaded = false;
bool g_class_registered = false;
std::wstring g_font_family = L"Segoe UI";

std::string WideToUtf8(const std::wstring& w) {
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

std::wstring Utf8ToWideLocal(const std::string& s) {
  if (s.empty()) return {};
  int len = ::MultiByteToWideChar(CP_UTF8, 0, s.c_str(),
                                  static_cast<int>(s.size()), nullptr, 0);
  if (len <= 0) return {};
  std::wstring out(len, 0);
  ::MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()),
                        out.data(), len);
  return out;
}

COLORREF AdjustColor(COLORREF c, int delta) {
  const int r = std::clamp(static_cast<int>(GetRValue(c)) + delta, 0, 255);
  const int g = std::clamp(static_cast<int>(GetGValue(c)) + delta, 0, 255);
  const int b = std::clamp(static_cast<int>(GetBValue(c)) + delta, 0, 255);
  return RGB(r, g, b);
}

COLORREF IdealOnColor(COLORREF bg) {
  const double luma =
      0.299 * GetRValue(bg) + 0.587 * GetGValue(bg) + 0.114 * GetBValue(bg);
  return luma > 165 ? RGB(23, 23, 23) : RGB(255, 255, 255);
}
}  // namespace

DesktopPopup::DesktopPopup() { LoadCalSansFontOnce(); }

DesktopPopup::~DesktopPopup() {
  if (reply_edit_) {
    ::DestroyWindow(reply_edit_);
    reply_edit_ = nullptr;
  }
  if (edit_bg_brush_) {
    ::DeleteObject(edit_bg_brush_);
    edit_bg_brush_ = nullptr;
  }
  if (edit_font_) {
    ::DeleteObject(edit_font_);
    edit_font_ = nullptr;
  }
  if (hwnd_) {
    ::KillTimer(hwnd_, kDismissTimerId);
    ::KillTimer(hwnd_, kAnimTimerId);
    ::KillTimer(hwnd_, kFeedbackTimerId);
    ::DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
}

void DesktopPopup::LoadCalSansFontOnce() {
  if (g_font_loaded) return;
  wchar_t exe_path[MAX_PATH] = {};
  if (!::GetModuleFileNameW(nullptr, exe_path, MAX_PATH)) return;
  std::wstring dir(exe_path);
  const auto slash = dir.find_last_of(L"\\/");
  if (slash != std::wstring::npos) dir = dir.substr(0, slash);
  const std::wstring font_path =
      dir + L"\\data\\flutter_assets\\assets\\fonts\\CalSans-Regular.ttf";
  if (::AddFontResourceExW(font_path.c_str(), FR_PRIVATE, nullptr) > 0) {
    g_font_family = L"Cal Sans";
  }
  g_font_loaded = true;
}

void DesktopPopup::EnsureWindowClass() {
  if (g_class_registered) return;
  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.style = CS_DROPSHADOW | CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = DesktopPopup::WndProc;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  wc.lpszClassName = kPopupClassName;
  ::RegisterClassExW(&wc);
  g_class_registered = true;
}

void DesktopPopup::UpdateEditControl(bool visible, int x, int y, int w, int h) {
  if (!hwnd_) return;
  if (!visible) {
    if (reply_edit_) {
      ::SetWindowTextW(reply_edit_, L"");
      ::ShowWindow(reply_edit_, SW_HIDE);
    }
    return;
  }

  if (edit_bg_brush_) {
    ::DeleteObject(edit_bg_brush_);
    edit_bg_brush_ = nullptr;
  }
  edit_bg_brush_ = ::CreateSolidBrush(opts_.is_dark ? RGB(43, 41, 36)
                                                    : RGB(246, 243, 234));

  if (!edit_font_) {
    edit_font_ = ::CreateFontW(-13, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                               DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                               CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                               DEFAULT_PITCH, g_font_family.c_str());
  }

  if (!reply_edit_) {
    reply_edit_ = ::CreateWindowExW(
        0, L"EDIT", L"",
        WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL | WS_TABSTOP, x, y, w, h, hwnd_,
        reinterpret_cast<HMENU>(static_cast<INT_PTR>(kReplyEditId)),
        ::GetModuleHandleW(nullptr), nullptr);
    ::SendMessageW(reply_edit_, WM_SETFONT,
                   reinterpret_cast<WPARAM>(edit_font_), TRUE);
    ::SendMessageW(reply_edit_, EM_SETCUEBANNER, TRUE,
                   reinterpret_cast<LPARAM>(L"Type a reply..."));
    ::SetWindowSubclass(reply_edit_, DesktopPopup::EditSubclassProc, 1,
                        reinterpret_cast<DWORD_PTR>(this));
  } else {
    ::SetWindowTextW(reply_edit_, L"");
    ::MoveWindow(reply_edit_, x, y, w, h, TRUE);
    ::ShowWindow(reply_edit_, SW_SHOW);
  }
  ::InvalidateRect(reply_edit_, nullptr, TRUE);
}

void DesktopPopup::Show(const Options& opts, int stack_bottom_y) {
  EnsureWindowClass();
  opts_ = opts;
  hover_target_ = HitTarget::None;
  press_target_ = HitTarget::None;
  showing_feedback_ = false;
  waiting_reply_result_ = false;
  reply_focused_ = false;
  feedback_text_.clear();
  if (hwnd_) ::KillTimer(hwnd_, kFeedbackTimerId);

  const bool is_call = (opts_.kind == "call" && !opts_.peer_id.empty());
  const bool has_otp = !opts_.otp_code.empty();
  const bool is_shot = (opts_.kind == "screenshot");
  const bool has_thumb =
      is_shot && opts_.thumb_w > 0 && opts_.thumb_h > 0 &&
      opts_.thumb_bgra.size() ==
          static_cast<size_t>(opts_.thumb_w * opts_.thumb_h * 4);
  const bool show_reply = opts_.can_reply && !is_call && !is_shot;

  int thumb_draw_w = 0;
  int thumb_draw_h = 0;
  if (has_thumb) {
    const int max_w = kPopupWidth - 36;
    const int max_h = 156;
    const double sw = static_cast<double>(max_w) / opts_.thumb_w;
    const double sh = static_cast<double>(max_h) / opts_.thumb_h;
    const double sc = std::min({sw, sh, 1.0});
    thumb_draw_w = std::max(40, static_cast<int>(opts_.thumb_w * sc));
    thumb_draw_h = std::max(40, static_cast<int>(opts_.thumb_h * sc));
  }

  int height = 114;
  if (is_call) {
    height = 156;
  } else if (is_shot) {
    height = (has_thumb ? (108 + thumb_draw_h + 12) : 112) + 48;
  } else {
    if (has_otp) height += 44;
    if (show_reply) height += 46;
  }
  height_ = height;

  RECT work = {};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  target_x_ = work.right - kPopupWidth - kMargin;
  target_y_ = stack_bottom_y - height_;
  start_y_ = target_y_ + 22;

  if (!hwnd_) {
    hwnd_ = ::CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
        kPopupClassName, L"LocoShare Notification", WS_POPUP, target_x_,
        start_y_, kPopupWidth, height_, nullptr, nullptr,
        ::GetModuleHandleW(nullptr), this);
  } else {
    ::SetWindowPos(hwnd_, HWND_TOPMOST, target_x_, start_y_, kPopupWidth,
                   height_, SWP_NOACTIVATE | SWP_SHOWWINDOW);
  }
  if (!hwnd_) return;

  HRGN rgn = ::CreateRoundRectRgn(0, 0, kPopupWidth + 1, height_ + 1, 22, 22);
  ::SetWindowRgn(hwnd_, rgn, TRUE);

  rc_close_ = {kPopupWidth - 40, 12, kPopupWidth - 12, 40};
  rc_answer_ = {};
  rc_decline_ = {};
  rc_otp_ = {};
  rc_send_reply_ = {};
  rc_copy_shot_ = {};
  rc_save_shot_ = {};
  rc_thumb_ = {};
  rc_reply_box_ = {};

  int cursor_y = height_ - 16;

  if (is_call) {
    rc_decline_ = {18, height_ - 50, 130, height_ - 14};
    rc_answer_ = {140, height_ - 50, kPopupWidth - 18, height_ - 14};
    UpdateEditControl(false, 0, 0, 0, 0);
  } else if (is_shot) {
    const int btn_top = height_ - 48;
    const int half = (kPopupWidth - 36 - 10) / 2;
    rc_copy_shot_ = {18, btn_top, 18 + half, height_ - 14};
    rc_save_shot_ = {18 + half + 10, btn_top, kPopupWidth - 18, height_ - 14};
    if (has_thumb) {
      const int tx = (kPopupWidth - thumb_draw_w) / 2;
      const int ty = 92;
      rc_thumb_ = {tx, ty, tx + thumb_draw_w, ty + thumb_draw_h};
    }
    UpdateEditControl(false, 0, 0, 0, 0);
  } else {
    if (show_reply) {
      const int row_top = cursor_y - 36;
      rc_send_reply_ = {kPopupWidth - 88, row_top, kPopupWidth - 18, cursor_y};
      rc_reply_box_ = {18, row_top, kPopupWidth - 96, cursor_y};
      UpdateEditControl(true, 28, row_top + 9, kPopupWidth - 134, 20);
      cursor_y = row_top - 10;
    } else {
      UpdateEditControl(false, 0, 0, 0, 0);
    }
    if (has_otp) {
      rc_otp_ = {18, cursor_y - 34, 192, cursor_y};
    }
  }

  anim_hiding_ = false;
  anim_moving_only_ = false;
  anim_step_ = 0;
  ::SetLayeredWindowAttributes(hwnd_, 0, 0, LWA_ALPHA);
  ::KillTimer(hwnd_, kAnimTimerId);
  ::SetTimer(hwnd_, kAnimTimerId, 16, nullptr);

  ::KillTimer(hwnd_, kDismissTimerId);
  const UINT timeout = is_call ? 30000 : (show_reply || is_shot ? 14000 : 7500);
  ::SetTimer(hwnd_, kDismissTimerId, timeout, nullptr);
  ::InvalidateRect(hwnd_, nullptr, TRUE);
  ::ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
  ::UpdateWindow(hwnd_);
}

void DesktopPopup::SetTargetBottomY(int bottom_y) {
  if (!hwnd_ || anim_hiding_) return;
  const int new_y = bottom_y - height_;
  if (new_y == target_y_) return;
  RECT wr = {};
  ::GetWindowRect(hwnd_, &wr);
  start_y_ = wr.top;
  target_y_ = new_y;
  anim_moving_only_ = true;
  anim_step_ = 0;
  ::KillTimer(hwnd_, kAnimTimerId);
  ::SetTimer(hwnd_, kAnimTimerId, 14, nullptr);
}

void DesktopPopup::Hide() {
  if (!hwnd_ || anim_hiding_) return;
  ::KillTimer(hwnd_, kDismissTimerId);
  ::KillTimer(hwnd_, kFeedbackTimerId);
  anim_hiding_ = true;
  anim_moving_only_ = false;
  anim_step_ = 0;
  ::KillTimer(hwnd_, kAnimTimerId);
  ::SetTimer(hwnd_, kAnimTimerId, 14, nullptr);
}

void DesktopPopup::ShowFeedback(const std::wstring& message,
                                COLORREF badge_color, UINT hide_after_ms) {
  if (!hwnd_) return;
  showing_feedback_ = true;
  feedback_text_ = message;
  feedback_color_ = badge_color;
  hover_target_ = HitTarget::None;
  press_target_ = HitTarget::None;
  if (reply_edit_) ::ShowWindow(reply_edit_, SW_HIDE);
  ::KillTimer(hwnd_, kDismissTimerId);
  ::KillTimer(hwnd_, kFeedbackTimerId);
  if (hide_after_ms > 0) {
    ::SetTimer(hwnd_, kFeedbackTimerId, hide_after_ms, nullptr);
  }
  ::InvalidateRect(hwnd_, nullptr, TRUE);
}

void DesktopPopup::ShowActionResult(bool ok, const std::wstring& message) {
  waiting_reply_result_ = false;
  if (!hwnd_) return;
  const std::wstring text =
      message.empty() ? (ok ? L"\u2713 Reply sent" : L"\u2715 Reply failed")
                      : message;
  ShowFeedback(text, ok ? RGB(24, 128, 56) : RGB(217, 48, 37),
               ok ? 1300 : 2800);
}

bool DesktopPopup::HasReplyText() const {
  if (!reply_edit_) return false;
  return ::GetWindowTextLengthW(reply_edit_) > 0;
}

void DesktopPopup::RestartDismissTimer(UINT timeout_ms) {
  if (!hwnd_) return;
  ::KillTimer(hwnd_, kDismissTimerId);
  if (reply_focused_ || HasReplyText() || waiting_reply_result_) return;
  ::SetTimer(hwnd_, kDismissTimerId, timeout_ms, nullptr);
}

void DesktopPopup::TickAnimation() {
  if (!hwnd_) return;
  anim_step_++;
  const double t =
      std::min(1.0, static_cast<double>(anim_step_) / kAnimSteps);
  const double ease = 1.0 - std::pow(1.0 - t, 3.0);

  if (anim_moving_only_) {
    const int y = start_y_ + static_cast<int>(std::round((target_y_ - start_y_) * ease));
    ::SetWindowPos(hwnd_, HWND_TOPMOST, target_x_, y, 0, 0,
                   SWP_NOSIZE | SWP_NOACTIVATE);
    if (anim_step_ >= kAnimSteps) {
      ::KillTimer(hwnd_, kAnimTimerId);
      anim_moving_only_ = false;
    }
    return;
  }

  if (!anim_hiding_) {
    const BYTE alpha = static_cast<BYTE>(std::round(255.0 * ease));
    const int y = start_y_ + static_cast<int>(std::round((target_y_ - start_y_) * ease));
    ::SetLayeredWindowAttributes(hwnd_, 0, alpha, LWA_ALPHA);
    ::SetWindowPos(hwnd_, HWND_TOPMOST, target_x_, y, 0, 0,
                   SWP_NOSIZE | SWP_NOACTIVATE);
    if (anim_step_ >= kAnimSteps) {
      ::KillTimer(hwnd_, kAnimTimerId);
    }
  } else {
    const BYTE alpha = static_cast<BYTE>(std::round(255.0 * (1.0 - ease)));
    const int y = target_y_ + static_cast<int>(std::round(16.0 * ease));
    ::SetLayeredWindowAttributes(hwnd_, 0, alpha, LWA_ALPHA);
    ::SetWindowPos(hwnd_, HWND_TOPMOST, target_x_, y, 0, 0,
                   SWP_NOSIZE | SWP_NOACTIVATE);
    if (anim_step_ >= kAnimSteps) {
      ::KillTimer(hwnd_, kAnimTimerId);
      anim_hiding_ = false;
      if (reply_edit_) ::ShowWindow(reply_edit_, SW_HIDE);
      ::ShowWindow(hwnd_, SW_HIDE);
      if (on_dismissed_) on_dismissed_(this);
    }
  }
}

void DesktopPopup::SubmitReply() {
  if (!reply_edit_ || waiting_reply_result_) return;
  wchar_t buf[512] = {};
  ::GetWindowTextW(reply_edit_, buf, 511);
  const std::string reply_utf8 = WideToUtf8(buf);
  if (reply_utf8.empty()) return;
  const std::string pid = opts_.peer_id;
  const std::string nkey = opts_.notif_key;
  waiting_reply_result_ = true;
  ShowFeedback(L"Sending reply...", opts_.is_dark ? RGB(74, 72, 65) : RGB(70, 70, 70),
               12000);
  if (on_action_) on_action_("reply", pid, reply_utf8, nkey);
}

void DesktopPopup::Paint(HDC hdc) {
  RECT rc = {};
  ::GetClientRect(hwnd_, &rc);
  const int w = rc.right - rc.left;
  const int h = rc.bottom - rc.top;

  HDC mem_dc = ::CreateCompatibleDC(hdc);
  HBITMAP bmp = ::CreateCompatibleBitmap(hdc, w, h);
  HGDIOBJ old_bmp = ::SelectObject(mem_dc, bmp);

  const COLORREF bg = opts_.is_dark ? RGB(26, 27, 32) : RGB(255, 253, 247);
  const COLORREF border =
      opts_.is_dark ? RGB(54, 56, 66) : RGB(230, 225, 212);
  const COLORREF text_main =
      opts_.is_dark ? RGB(248, 246, 240) : RGB(23, 23, 23);
  const COLORREF text_muted =
      opts_.is_dark ? RGB(178, 180, 188) : RGB(104, 104, 104);
  const COLORREF surface_soft =
      opts_.is_dark ? RGB(40, 42, 50) : RGB(245, 242, 233);

  HBRUSH bg_brush = ::CreateSolidBrush(bg);
  HPEN border_pen = ::CreatePen(PS_SOLID, 1, border);
  HGDIOBJ old_br = ::SelectObject(mem_dc, bg_brush);
  HGDIOBJ old_pen = ::SelectObject(mem_dc, border_pen);
  ::RoundRect(mem_dc, 0, 0, w, h, 22, 22);
  ::SelectObject(mem_dc, old_pen);
  ::SelectObject(mem_dc, old_br);
  ::DeleteObject(border_pen);
  ::DeleteObject(bg_brush);

  ::SetBkMode(mem_dc, TRANSPARENT);

  HFONT f_tag = ::CreateFontW(-11, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                              DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                              CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                              DEFAULT_PITCH, g_font_family.c_str());
  HFONT f_title = ::CreateFontW(-15, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                                DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                                CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                                DEFAULT_PITCH, g_font_family.c_str());
  HFONT f_body = ::CreateFontW(-13, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                               DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                               CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                               DEFAULT_PITCH, g_font_family.c_str());

  HPEN null_pen = ::CreatePen(PS_NULL, 0, 0);
  old_pen = ::SelectObject(mem_dc, null_pen);

  if (showing_feedback_) {
    const int pill_w = std::min(w - 56, 260);
    const int pill_h = 44;
    const int px = (w - pill_w) / 2;
    const int py = (h - pill_h) / 2;
    HBRUSH pbr = ::CreateSolidBrush(feedback_color_);
    ::SelectObject(mem_dc, pbr);
    ::RoundRect(mem_dc, px, py, px + pill_w, py + pill_h, 22, 22);
    ::DeleteObject(pbr);
    HGDIOBJ prev_f = ::SelectObject(mem_dc, f_title);
    ::SetTextColor(mem_dc, RGB(255, 255, 255));
    RECT rf = {px, py - 1, px + pill_w, py + pill_h - 1};
    ::DrawTextW(mem_dc, feedback_text_.c_str(), -1, &rf,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    ::SelectObject(mem_dc, old_pen);
    ::DeleteObject(null_pen);
    ::SelectObject(mem_dc, prev_f);
    ::DeleteObject(f_tag);
    ::DeleteObject(f_title);
    ::DeleteObject(f_body);
    ::BitBlt(hdc, 0, 0, w, h, mem_dc, 0, 0, SRCCOPY);
    ::SelectObject(mem_dc, old_bmp);
    ::DeleteObject(bmp);
    ::DeleteDC(mem_dc);
    return;
  }

  // Real source app icon or accent dot fallback
  const bool has_icon =
      opts_.icon_w > 0 && opts_.icon_h > 0 &&
      opts_.icon_bgra.size() ==
          static_cast<size_t>(opts_.icon_w * opts_.icon_h * 4);
  int label_left = 31;
  if (has_icon) {
    HDC icon_dc = ::CreateCompatibleDC(mem_dc);
    BITMAPINFO bmi = {};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = opts_.icon_w;
    bmi.bmiHeader.biHeight = -opts_.icon_h;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP icon_bmp =
        ::CreateDIBSection(icon_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (icon_bmp && bits) {
      memcpy(bits, opts_.icon_bgra.data(), opts_.icon_bgra.size());
      HGDIOBJ old_icon_bmp = ::SelectObject(icon_dc, icon_bmp);
      BLENDFUNCTION bf = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
      ::AlphaBlend(mem_dc, 18, 12, 20, 20, icon_dc, 0, 0, opts_.icon_w,
                   opts_.icon_h, bf);
      ::SelectObject(icon_dc, old_icon_bmp);
      ::DeleteObject(icon_bmp);
      label_left = 44;
    }
    ::DeleteDC(icon_dc);
  } else {
    HBRUSH dot_br = ::CreateSolidBrush(opts_.accent_color);
    old_br = ::SelectObject(mem_dc, dot_br);
    ::Ellipse(mem_dc, 18, 19, 25, 26);
    ::SelectObject(mem_dc, old_br);
    ::DeleteObject(dot_br);
  }

  const std::wstring header_label =
      opts_.app_name.empty() ? L"LocoShare" : opts_.app_name;
  HGDIOBJ old_font = ::SelectObject(mem_dc, f_tag);
  ::SetTextColor(mem_dc, opts_.is_dark ? opts_.accent_color : RGB(104, 104, 104));
  RECT r_tag = {label_left, 14, w - 46, 30};
  ::DrawTextW(mem_dc, header_label.c_str(), -1, &r_tag,
              DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS |
                  DT_NOPREFIX);

  if (hover_target_ == HitTarget::Close || press_target_ == HitTarget::Close) {
    HBRUSH cbr = ::CreateSolidBrush(
        press_target_ == HitTarget::Close ? AdjustColor(surface_soft, -12)
                                          : surface_soft);
    ::SelectObject(mem_dc, cbr);
    ::Ellipse(mem_dc, rc_close_.left, rc_close_.top, rc_close_.right,
              rc_close_.bottom);
    ::DeleteObject(cbr);
  }
  ::SelectObject(mem_dc, f_body);
  ::SetTextColor(mem_dc, hover_target_ == HitTarget::Close ? text_main : text_muted);
  RECT r_x = {rc_close_.left, rc_close_.top - 1, rc_close_.right,
              rc_close_.bottom - 1};
  ::DrawTextW(mem_dc, L"\u2715", -1, &r_x,
              DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);

  ::SelectObject(mem_dc, f_title);
  ::SetTextColor(mem_dc, text_main);
  RECT r_title = {18, 34, w - 46, 56};
  ::DrawTextW(mem_dc, opts_.title.c_str(), -1, &r_title,
              DT_LEFT | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);

  ::SelectObject(mem_dc, f_body);
  ::SetTextColor(mem_dc, text_muted);
  const bool is_call = (opts_.kind == "call" && !opts_.peer_id.empty());
  const bool is_shot = (opts_.kind == "screenshot");
  int body_bottom = h - 14;
  if (is_call) {
    body_bottom = h - 56;
  } else if (is_shot) {
    body_bottom = rc_thumb_.bottom > rc_thumb_.top ? 88 : h - 54;
  } else if (!opts_.otp_code.empty()) {
    body_bottom = rc_otp_.top - 8;
  } else if (opts_.can_reply) {
    body_bottom = rc_send_reply_.top - 8;
  }
  RECT r_body = {18, 58, w - 18, body_bottom};
  ::DrawTextW(mem_dc, opts_.body.c_str(), -1, &r_body,
              DT_LEFT | DT_WORDBREAK | DT_END_ELLIPSIS | DT_NOPREFIX);

  auto draw_btn = [&](const RECT& r, COLORREF base_fill, COLORREF fg,
                      const std::wstring& label, HFONT font,
                      HitTarget target_id) {
    const bool pressed = (press_target_ == target_id);
    const bool hovered = (hover_target_ == target_id);
    COLORREF fill = base_fill;
    if (pressed) {
      fill = AdjustColor(base_fill, -26);
    } else if (hovered) {
      fill = AdjustColor(base_fill, opts_.is_dark ? 16 : -12);
    }
    RECT rr = r;
    if (pressed) {
      rr.top += 1;
      rr.bottom += 1;
    }
    HBRUSH br = ::CreateSolidBrush(fill);
    ::SelectObject(mem_dc, br);
    ::RoundRect(mem_dc, rr.left, rr.top, rr.right, rr.bottom, 14, 14);
    ::SetTextColor(mem_dc, fg);
    ::SelectObject(mem_dc, font);
    RECT rt = {rr.left, rr.top - 1, rr.right, rr.bottom - 1};
    ::DrawTextW(mem_dc, label.c_str(), -1, &rt,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    ::DeleteObject(br);
  };

  if (is_shot) {
    if (rc_thumb_.right > rc_thumb_.left && rc_thumb_.bottom > rc_thumb_.top &&
        !opts_.thumb_bgra.empty()) {
      BITMAPINFO bmi = {};
      bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
      bmi.bmiHeader.biWidth = opts_.thumb_w;
      bmi.bmiHeader.biHeight = -opts_.thumb_h;
      bmi.bmiHeader.biPlanes = 1;
      bmi.bmiHeader.biBitCount = 32;
      bmi.bmiHeader.biCompression = BI_RGB;
      ::SetStretchBltMode(mem_dc, HALFTONE);
      ::StretchDIBits(mem_dc, rc_thumb_.left, rc_thumb_.top,
                      rc_thumb_.right - rc_thumb_.left,
                      rc_thumb_.bottom - rc_thumb_.top, 0, 0, opts_.thumb_w,
                      opts_.thumb_h, opts_.thumb_bgra.data(), &bmi,
                      DIB_RGB_COLORS, SRCCOPY);
    }
    draw_btn(rc_copy_shot_, surface_soft, text_main, L"Copy", f_body,
             HitTarget::CopyShot);
    draw_btn(rc_save_shot_, opts_.accent_color, IdealOnColor(opts_.accent_color),
             L"Save to PC", f_body, HitTarget::SaveShot);
  }

  if (is_call) {
    draw_btn(rc_decline_, RGB(217, 48, 37), RGB(255, 255, 255), L"Decline",
             f_body, HitTarget::Decline);
    draw_btn(rc_answer_, opts_.accent_color, IdealOnColor(opts_.accent_color),
             L"Answer on Phone", f_title, HitTarget::Answer);
  }

  if (!is_call && !is_shot && !opts_.otp_code.empty()) {
    std::wstring otp_label = L"Copy OTP: " + Utf8ToWideLocal(opts_.otp_code);
    draw_btn(rc_otp_, opts_.accent_color, IdealOnColor(opts_.accent_color),
             otp_label, f_body, HitTarget::Otp);
  }

  if (opts_.can_reply && !is_call && !is_shot) {
    HBRUSH edit_br = ::CreateSolidBrush(surface_soft);
    ::SelectObject(mem_dc, edit_br);
    ::RoundRect(mem_dc, rc_reply_box_.left, rc_reply_box_.top,
                rc_reply_box_.right, rc_reply_box_.bottom, 14, 14);
    ::DeleteObject(edit_br);
    draw_btn(rc_send_reply_, opts_.accent_color,
             IdealOnColor(opts_.accent_color), L"Send", f_body,
             HitTarget::SendReply);
  }

  ::SelectObject(mem_dc, old_pen);
  ::DeleteObject(null_pen);
  ::SelectObject(mem_dc, old_font);
  ::DeleteObject(f_tag);
  ::DeleteObject(f_title);
  ::DeleteObject(f_body);

  ::BitBlt(hdc, 0, 0, w, h, mem_dc, 0, 0, SRCCOPY);
  ::SelectObject(mem_dc, old_bmp);
  ::DeleteObject(bmp);
  ::DeleteDC(mem_dc);
}

DesktopPopup::HitTarget DesktopPopup::HitTest(int x, int y) const {
  POINT pt = {x, y};
  if (::PtInRect(&rc_close_, pt)) return HitTarget::Close;
  if (opts_.kind == "call" && !opts_.peer_id.empty()) {
    if (::PtInRect(&rc_answer_, pt)) return HitTarget::Answer;
    if (::PtInRect(&rc_decline_, pt)) return HitTarget::Decline;
  }
  if (opts_.kind == "screenshot") {
    if (::PtInRect(&rc_copy_shot_, pt)) return HitTarget::CopyShot;
    if (::PtInRect(&rc_save_shot_, pt)) return HitTarget::SaveShot;
  }
  if (!opts_.otp_code.empty() && ::PtInRect(&rc_otp_, pt)) return HitTarget::Otp;
  if (opts_.can_reply && ::PtInRect(&rc_send_reply_, pt))
    return HitTarget::SendReply;
  if (opts_.can_reply && ::PtInRect(&rc_reply_box_, pt))
    return HitTarget::ReplyBox;
  return HitTarget::None;
}

void DesktopPopup::HandleClick(int x, int y) {
  if (showing_feedback_) {
    Hide();
    return;
  }
  const auto hit = HitTest(x, y);
  const auto pid = opts_.peer_id;
  switch (hit) {
    case HitTarget::Close:
      Hide();
      return;
    case HitTarget::Answer:
      if (on_action_) on_action_("answer", pid, "", "");
      ShowFeedback(L"\u2713 Answering on phone...", RGB(24, 128, 56));
      return;
    case HitTarget::Decline:
      if (on_action_) on_action_("end", pid, "", "");
      ShowFeedback(L"Call declined", RGB(217, 48, 37));
      return;
    case HitTarget::CopyShot:
      if (on_action_) on_action_("copy_screenshot", pid, "", "");
      ShowFeedback(L"\u2713 Copied to clipboard", RGB(24, 128, 56));
      return;
    case HitTarget::SaveShot:
      if (on_action_) on_action_("save_screenshot", pid, "", "");
      ShowFeedback(L"\u2713 Saved to PC", RGB(24, 128, 56));
      return;
    case HitTarget::Otp: {
      const auto code = opts_.otp_code;
      if (on_action_) on_action_("copy_otp", pid, code, "");
      ShowFeedback(L"\u2713 OTP copied", RGB(24, 128, 56));
      return;
    }
    case HitTarget::SendReply:
      SubmitReply();
      return;
    case HitTarget::ReplyBox:
      if (reply_edit_) {
        ::SetForegroundWindow(hwnd_);
        ::SetFocus(reply_edit_);
      }
      return;
    case HitTarget::None:
      Hide();
      return;
  }
}

LRESULT CALLBACK DesktopPopup::EditSubclassProc(HWND hwnd, UINT msg,
                                                WPARAM wparam, LPARAM lparam,
                                                UINT_PTR sub_id,
                                                DWORD_PTR ref_data) {
  auto* self = reinterpret_cast<DesktopPopup*>(ref_data);
  if (self && msg == WM_KEYDOWN) {
    if (wparam == VK_RETURN) {
      self->SubmitReply();
      return 0;
    }
    if (wparam == VK_ESCAPE) {
      self->Hide();
      return 0;
    }
    ::KillTimer(self->hwnd_, kDismissTimerId);
  }
  if (self && msg == WM_LBUTTONDOWN) {
    self->reply_focused_ = true;
    ::KillTimer(self->hwnd_, kDismissTimerId);
    ::SetForegroundWindow(self->hwnd_);
    ::SetFocus(hwnd);
  }
  return ::DefSubclassProc(hwnd, msg, wparam, lparam);
}

LRESULT CALLBACK DesktopPopup::WndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                       LPARAM lparam) {
  DesktopPopup* self = nullptr;
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    self = reinterpret_cast<DesktopPopup*>(cs->lpCreateParams);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    self->hwnd_ = hwnd;
  } else {
    self = reinterpret_cast<DesktopPopup*>(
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
      case WM_CTLCOLOREDIT: {
        HDC edc = reinterpret_cast<HDC>(wparam);
        ::SetTextColor(edc, self->opts_.is_dark ? RGB(248, 246, 240)
                                                : RGB(23, 23, 23));
        ::SetBkColor(edc, self->opts_.is_dark ? RGB(40, 42, 50)
                                              : RGB(245, 242, 233));
        return reinterpret_cast<LRESULT>(self->edit_bg_brush_);
      }
      case WM_MOUSEMOVE: {
        if (!self->tracking_mouse_) {
          TRACKMOUSEEVENT tme = {sizeof(tme), TME_LEAVE, hwnd, 0};
          ::TrackMouseEvent(&tme);
          self->tracking_mouse_ = true;
        }
        const auto hit = self->HitTest(GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
        if (hit != self->hover_target_) {
          self->hover_target_ = hit;
          ::SetCursor(::LoadCursorW(
              nullptr,
              hit == HitTarget::None
                  ? IDC_ARROW
                  : (hit == HitTarget::ReplyBox ? IDC_IBEAM : IDC_HAND)));
          ::InvalidateRect(hwnd, nullptr, FALSE);
        }
        return 0;
      }
      case WM_MOUSELEAVE:
        self->tracking_mouse_ = false;
        self->hover_target_ = HitTarget::None;
        self->press_target_ = HitTarget::None;
        ::InvalidateRect(hwnd, nullptr, FALSE);
        return 0;
      case WM_LBUTTONDOWN: {
        const int x = GET_X_LPARAM(lparam);
        const int y = GET_Y_LPARAM(lparam);
        self->press_target_ = self->HitTest(x, y);
        ::SetCapture(hwnd);
        ::InvalidateRect(hwnd, nullptr, FALSE);
        return 0;
      }
      case WM_LBUTTONUP: {
        const int x = GET_X_LPARAM(lparam);
        const int y = GET_Y_LPARAM(lparam);
        const auto pressed = self->press_target_;
        self->press_target_ = HitTarget::None;
        ::ReleaseCapture();
        ::InvalidateRect(hwnd, nullptr, FALSE);
        if (pressed == self->HitTest(x, y)) {
          self->HandleClick(x, y);
        }
        return 0;
      }
      case WM_COMMAND:
        if (LOWORD(wparam) == kReplyEditId) {
          const WORD notify = HIWORD(wparam);
          if (notify == EN_SETFOCUS || notify == EN_CHANGE) {
            self->reply_focused_ = (notify == EN_SETFOCUS) || self->reply_focused_;
            ::KillTimer(hwnd, kDismissTimerId);
          } else if (notify == EN_KILLFOCUS) {
            self->reply_focused_ = false;
            self->RestartDismissTimer(12000);
          }
        }
        break;
      case WM_TIMER:
        if (wparam == kDismissTimerId) {
          if (self->reply_focused_ || self->HasReplyText() ||
              self->waiting_reply_result_) {
            ::KillTimer(hwnd, kDismissTimerId);
            return 0;
          }
          self->Hide();
          return 0;
        }
        if (wparam == kFeedbackTimerId) {
          self->waiting_reply_result_ = false;
          self->Hide();
          return 0;
        }
        if (wparam == kAnimTimerId) {
          self->TickAnimation();
          return 0;
        }
        break;
      case WM_MOUSEACTIVATE: {
        POINT pt = {};
        ::GetCursorPos(&pt);
        ::ScreenToClient(hwnd, &pt);
        if (self->opts_.can_reply && self->reply_edit_ &&
            ::PtInRect(&self->rc_reply_box_, pt)) {
          return MA_ACTIVATE;
        }
        return MA_NOACTIVATE;
      }
    }
  }
  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

// --- DesktopPopupManager (real vertical bottom-to-top stacking!) ---

void DesktopPopupManager::Show(const DesktopPopup::Options& opts) {
  // BUG-001: Always replace/update any existing visible call popup for the same peer
  // so repeated RINGING broadcasts (dual-SIM / number update) never stack two popups.
  if (opts.kind == "call") {
    for (auto& p : popups_) {
      if (p->Kind() == "call" && p->IsVisible() &&
          (opts.peer_id.empty() || p->PeerId() == opts.peer_id)) {
        p->Show(opts, 0);
        Relayout();
        return;
      }
    }
  }

  // Reuse/replace existing popup with the exact same notif_key (updates in place)
  if (!opts.notif_key.empty()) {
    for (auto& p : popups_) {
      if (p->NotifKey() == opts.notif_key && p->IsVisible()) {
        p->Show(opts, 0);
        Relayout();
        return;
      }
    }
  }

  // Drop oldest non-replying popup if stack exceeds kMaxVisible
  while (popups_.size() >= kMaxVisible) {
    bool removed = false;
    for (auto it = popups_.begin(); it != popups_.end(); ++it) {
      if (!(*it)->IsWaitingReply()) {
        popups_.erase(it);
        removed = true;
        break;
      }
    }
    if (!removed) break;
  }

  RECT work = {};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  int stack_bottom = work.bottom - kBottomMargin;
  for (const auto& existing : popups_) {
    if (existing->IsVisible()) {
      stack_bottom -= existing->Height() + kStackGap;
    }
  }

  auto popup = std::make_unique<DesktopPopup>();
  DesktopPopup* raw = popup.get();
  popup->SetActionCallback(
      [this, raw](const std::string& action, const std::string& peer_id,
                  const std::string& extra, const std::string& notif_key) {
        if (action == "reply") last_reply_target_ = raw;
        if (on_action_) on_action_(action, peer_id, extra, notif_key);
      });
  popup->SetDismissedCallback([this](DesktopPopup* self) {
    if (last_reply_target_ == self) last_reply_target_ = nullptr;
    popups_.erase(std::remove_if(popups_.begin(), popups_.end(),
                                 [self](const std::unique_ptr<DesktopPopup>& p) {
                                   return p.get() == self;
                                 }),
                  popups_.end());
    Relayout();
  });

  // Insert at end (newest at bottom or top — stack upward so newest is always crisp!)
  popups_.push_back(std::move(popup));
  raw->Show(opts, stack_bottom);
}

void DesktopPopupManager::Relayout() {
  RECT work = {};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  int bottom_y = work.bottom - kBottomMargin;
  for (const auto& p : popups_) {
    if (p->IsVisible()) {
      p->SetTargetBottomY(bottom_y);
      bottom_y -= p->Height() + kStackGap;
    }
  }
}

void DesktopPopupManager::ShowActionResult(bool ok, const std::wstring& message) {
  if (last_reply_target_) {
    last_reply_target_->ShowActionResult(ok, message);
    return;
  }
  for (auto it = popups_.rbegin(); it != popups_.rend(); ++it) {
    if ((*it)->IsWaitingReply()) {
      (*it)->ShowActionResult(ok, message);
      return;
    }
  }
}

void DesktopPopupManager::HideCallPopup(const std::string& peer_id) {
  for (const auto& p : popups_) {
    if (p->Kind() == "call" && (peer_id.empty() || p->PeerId() == peer_id)) {
      p->Hide();
    }
  }
}

void DesktopPopupManager::HideAll() {
  for (const auto& p : popups_) {
    p->Hide();
  }
}
