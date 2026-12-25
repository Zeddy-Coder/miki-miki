#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include "media_controls.h"
#include "win32_window.h"

// WM_COPYDATA's mark for a miki:// link handed over by a second start (main.cpp)
constexpr ULONG_PTR kLinkMessage = 0x4D494B49;  // "MIKI"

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

  // System media controls (media keys, overlay)
  std::unique_ptr<MediaControls> media_controls_;

  // miki:// links handed over to this window, on to Dart (lib/services/windows_links.dart)
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> links_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
