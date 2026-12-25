#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

// One running app: a second start (a miki:// link opened from a browser, the control desk) hands its link to the
// running window and quits. kLinkMessage marks the WM_COPYDATA (flutter_window.cpp passes it on to Dart).
static bool HandOverToRunningApp() {
  ::CreateMutexW(nullptr, TRUE, L"MikiMiki.SingleInstance");
  if (::GetLastError() != ERROR_ALREADY_EXISTS) return false;
  // By its title too: every Flutter app's window has this class (the Miki Miki listener's among them), and a link
  // handed to that one was lost
  HWND other = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Miki Miki");
  if (other == nullptr) return false;  // the other one is starting or gone: this one runs
  std::string link;
  for (const auto& a : GetCommandLineArguments()) {
    if (a.rfind("miki://", 0) == 0) link = a;
  }
  if (!link.empty()) {
    COPYDATASTRUCT data{kLinkMessage, static_cast<DWORD>(link.size()), const_cast<char*>(link.data())};
    ::SendMessageW(other, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data));
  }
  if (::IsIconic(other)) ::ShowWindow(other, SW_RESTORE);
  ::ShowWindow(other, SW_SHOW);
  ::SetForegroundWindow(other);
  return true;
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  if (HandOverToRunningApp()) return EXIT_SUCCESS;

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Miki Miki", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
