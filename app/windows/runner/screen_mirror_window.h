#ifndef RUNNER_SCREEN_MIRROR_WINDOW_H_
#define RUNNER_SCREEN_MIRROR_WINDOW_H_

#include <windows.h>
#include <wincodec.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

/// Standalone native Win32 OS window for Screen Mirroring:
/// - Matches active LocoShare theme palette & Cal Sans font
/// - Independent taskbar window, resizable, maximizable, dual-monitor friendly
/// - Auto-rotates between Portrait & Landscape when phone orientation changes
/// - Android bottom system navigation bar (Back / Home / Recents)
/// - Hardware WIC JPEG decode + double-buffered GDI render
/// - Zero move-flood remote mouse/wheel/keyboard forwarding
class ScreenMirrorWindow {
 public:
  using InputCallback = std::function<void(const std::string& kind,
                                           double norm_x,
                                           double norm_y,
                                           double norm_x2,
                                           double norm_y2,
                                           int dur_ms,
                                           const std::string& action,
                                           int vk,
                                           const std::string& text)>;
  using CloseCallback = std::function<void()>;

  struct Theme {
    COLORREF bg = RGB(13, 17, 23);
    COLORREF card = RGB(22, 27, 34);
    COLORREF border = RGB(48, 54, 61);
    COLORREF text = RGB(240, 246, 252);
    COLORREF sub_text = RGB(139, 148, 158);
    COLORREF accent = RGB(255, 213, 79);
    bool is_dark = true;
  };

  ScreenMirrorWindow();
  ~ScreenMirrorWindow();

  void SetInputCallback(InputCallback cb) { on_input_ = std::move(cb); }
  void SetCloseCallback(CloseCallback cb) { on_close_ = std::move(cb); }

  bool Open(const std::wstring& title, bool is_android, const Theme& theme);
  void UpdateFrameJpeg(const uint8_t* data, size_t size);
  void SetLocked(bool locked);
  void Close();
  bool IsOpen() const { return hwnd_ != nullptr && ::IsWindow(hwnd_); }

 private:
  enum class Hit {
    None,
    RemoteToggle,
    TopMostToggle,
    StopBtn,
    NavBack,
    NavHome,
    NavRecents,
  };

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                  LPARAM lparam);
  static void LoadCalSansOnce();
  void EnsureWindowClass();
  void EnsureWicFactory();
  bool DecodeJpegToBgra(const uint8_t* data, size_t size);
  void MaybeAutoRotateWindow();
  void Paint(HDC hdc);
  void LayoutBars(int w, int h);
  Hit HitBars(int x, int y) const;
  bool MapToImageRect(int x, int y, double* nx, double* ny,
                      bool clamp_inside) const;

  HWND hwnd_ = nullptr;
  IWICImagingFactory* wic_factory_ = nullptr;
  bool class_registered_ = false;
  bool is_android_ = false;
  bool remote_enabled_ = true;
  bool always_on_top_ = false;
  bool closing_silently_ = false;
  bool tracking_mouse_ = false;
  bool last_landscape_ = false;
  bool has_seen_orientation_ = false;
  double last_aspect_ = 0.0;
  bool phone_locked_ = false;
  Theme theme_;
  std::wstring title_ = L"Screen Mirror";

  std::vector<uint8_t> frame_bgra_;
  int frame_w_ = 0;
  int frame_h_ = 0;
  RECT rc_image_ = {};

  RECT rc_remote_ = {};
  RECT rc_top_ = {};
  RECT rc_stop_ = {};
  RECT rc_nav_back_ = {};
  RECT rc_nav_home_ = {};
  RECT rc_nav_recents_ = {};

  Hit hover_hit_ = Hit::None;
  Hit press_hit_ = Hit::None;

  // Atomic gesture tracking for Android (1 packet = 1 reliable tap/swipe!)
  bool drag_active_ = false;
  double drag_start_nx_ = 0.0;
  double drag_start_ny_ = 0.0;
  ULONGLONG drag_start_ms_ = 0;

  ULONGLONG fps_window_start_ = 0;
  int fps_frames_ = 0;
  int current_fps_ = 0;

  InputCallback on_input_;
  CloseCallback on_close_;
};

#endif  // RUNNER_SCREEN_MIRROR_WINDOW_H_
