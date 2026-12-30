#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <mutex>
#include <vector>

#include "bt_hfp_manager.h"
#include "desktop_popup.h"
#include "screen_mirror_window.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Stacked native floating desktop notification popups (Crabbiq-style, zero PowerShell).
  std::unique_ptr<DesktopPopupManager> desktop_popup_;
  // Standalone separate OS window for Screen Mirroring (independent taskbar window + WIC JPEG decode).
  std::unique_ptr<ScreenMirrorWindow> mirror_window_;
  // Standalone native Bluetooth Hands-Free (HFP) + WASAPI two-way audio bridge.
  std::unique_ptr<BtHfpManager> bt_hfp_;
  std::mutex bt_events_mu_;
  std::vector<BtHfpEvent> bt_events_queue_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> win32_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
