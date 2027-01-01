#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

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

  void ApplyFullScreen(HWND hwnd, bool enable);
  bool pending_fullscreen_ = false;
  bool fullscreen_queued_ = false;
  RECT windowRect{};
  WINDOWPLACEMENT saved_placement_{ sizeof(WINDOWPLACEMENT) };
  bool has_saved_rect_ = false;
  bool has_saved_placement_ = false;
  bool is_fullscreen_ = false;
  LONG saved_style_ = WS_OVERLAPPEDWINDOW;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
