#ifndef RUNNER_DESKTOP_POPUP_H_
#define RUNNER_DESKTOP_POPUP_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

class DesktopPopup {
 public:
  using ActionCallback = std::function<void(const std::string& action,
                                            const std::string& peer_id,
                                            const std::string& extra,
                                            const std::string& notif_key)>;
  using DismissedCallback = std::function<void(DesktopPopup* self)>;

  struct Options {
    std::wstring title;
    std::wstring body;
    std::wstring app_name;
    std::string kind;
    std::string peer_id;
    std::string otp_code;
    std::string notif_key;
    bool can_reply = false;
    std::vector<uint8_t> thumb_bgra;
    int thumb_w = 0;
    int thumb_h = 0;
    std::vector<uint8_t> icon_bgra;
    int icon_w = 0;
    int icon_h = 0;
    COLORREF accent_color = RGB(255, 213, 79);
    bool is_dark = false;
  };

  DesktopPopup();
  ~DesktopPopup();

  void SetActionCallback(ActionCallback cb) { on_action_ = std::move(cb); }
  void SetDismissedCallback(DismissedCallback cb) {
    on_dismissed_ = std::move(cb);
  }
  void Show(const Options& opts, int stack_bottom_y);
  void SetTargetBottomY(int bottom_y);
  int Height() const { return height_; }
  bool IsVisible() const { return hwnd_ != nullptr && !anim_hiding_ && ::IsWindowVisible(hwnd_); }
  bool IsWaitingReply() const { return waiting_reply_result_; }
  const std::string& NotifKey() const { return opts_.notif_key; }
  const std::string& Kind() const { return opts_.kind; }
  const std::string& PeerId() const { return opts_.peer_id; }
  void ShowActionResult(bool ok, const std::wstring& message);
  void Hide();

 private:
  enum class HitTarget {
    None,
    Close,
    Answer,
    Decline,
    Otp,
    SendReply,
    CopyShot,
    SaveShot,
    ReplyBox,
  };

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                  LPARAM lparam);
  static LRESULT CALLBACK EditSubclassProc(HWND hwnd, UINT msg, WPARAM wparam,
                                           LPARAM lparam, UINT_PTR sub_id,
                                           DWORD_PTR ref_data);
  static void LoadCalSansFontOnce();
  void Paint(HDC hdc);
  HitTarget HitTest(int x, int y) const;
  void HandleClick(int x, int y);
  void SubmitReply();
  bool HasReplyText() const;
  void RestartDismissTimer(UINT timeout_ms);
  void ShowFeedback(const std::wstring& message, COLORREF badge_color,
                    UINT hide_after_ms = 1250);
  void EnsureWindowClass();
  void UpdateEditControl(bool visible, int x, int y, int w, int h);
  void TickAnimation();

  HWND hwnd_ = nullptr;
  HWND reply_edit_ = nullptr;
  HBRUSH edit_bg_brush_ = nullptr;
  HFONT edit_font_ = nullptr;
  bool tracking_mouse_ = false;
  int height_ = 114;

  HitTarget hover_target_ = HitTarget::None;
  HitTarget press_target_ = HitTarget::None;

  // Slide + fade + stack reposition animation
  int target_x_ = 0;
  int target_y_ = 0;
  int start_y_ = 0;
  int anim_step_ = 0;
  bool anim_hiding_ = false;
  bool anim_moving_only_ = false;

  // Post-action confirmation feedback state
  bool showing_feedback_ = false;
  bool waiting_reply_result_ = false;
  bool reply_focused_ = false;
  std::wstring feedback_text_;
  COLORREF feedback_color_ = RGB(24, 128, 56);

  Options opts_;

  RECT rc_close_ = {};
  RECT rc_answer_ = {};
  RECT rc_decline_ = {};
  RECT rc_otp_ = {};
  RECT rc_send_reply_ = {};
  RECT rc_copy_shot_ = {};
  RECT rc_save_shot_ = {};
  RECT rc_thumb_ = {};
  RECT rc_reply_box_ = {};
  ActionCallback on_action_;
  DismissedCallback on_dismissed_;
};

/// Manages multiple simultaneously visible floating desktop popups stacked
/// cleanly bottom-to-top along the right edge of the work area (never overlapping).
class DesktopPopupManager {
 public:
  void SetActionCallback(DesktopPopup::ActionCallback cb) {
    on_action_ = std::move(cb);
  }
  void Show(const DesktopPopup::Options& opts);
  void ShowActionResult(bool ok, const std::wstring& message);
  void HideCallPopup(const std::string& peer_id);
  void HideAll();

 private:
  void Relayout();
  static constexpr size_t kMaxVisible = 4;
  static constexpr int kStackGap = 12;
  static constexpr int kBottomMargin = 20;

  std::vector<std::unique_ptr<DesktopPopup>> popups_;
  DesktopPopup::ActionCallback on_action_;
  DesktopPopup* last_reply_target_ = nullptr;
};

#endif  // RUNNER_DESKTOP_POPUP_H_
