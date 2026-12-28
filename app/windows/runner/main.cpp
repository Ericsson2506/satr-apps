#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // A window for one stream, opened by the main one.
  const bool stream_window = std::any_of(
      command_line_arguments.begin(), command_line_arguments.end(),
      [](const std::string& argument) {
        return argument.rfind("--stream=", 0) == 0;
      });

  const auto has = [&command_line_arguments](const char* argument) {
    return std::find(command_line_arguments.begin(),
                     command_line_arguments.end(),
                     argument) != command_line_arguments.end();
  };
  // Windows starts the app this way, see system.cpp.
  const bool hidden = has("--hidden");
  // For shortcuts and for programs with buttons of their own.
  const int command = has("--share")          ? FlutterWindow::kCommandScreen
                      : has("--share-camera") ? FlutterWindow::kCommandCamera
                                              : FlutterWindow::kCommandShow;

  // The main window is open once. It may be hidden while it shares the screen.
  HANDLE only = nullptr;
  if (!stream_window) {
    only = ::CreateMutexW(nullptr, TRUE, L"Local\\pl.wnryba.satr");
    if (::GetLastError() == ERROR_ALREADY_EXISTS) {
      ::AllowSetForegroundWindow(ASFW_ANY);
      if (!hidden || command != FlutterWindow::kCommandShow) {
        ::PostMessageW(HWND_BROADCAST, FlutterWindow::CommandMessage(),
                       command, 0);
      }
      return EXIT_SUCCESS;
    }
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, !stream_window, hidden && !stream_window,
                       command);
  // Windows for streams do not cover each other.
  const unsigned int step =
      stream_window ? 40 + ::GetCurrentProcessId() / 4 % 8 * 30 : 10;
  Win32Window::Point origin(step, step);
  Win32Window::Size size(stream_window ? 960 : 1280,
                         stream_window ? 540 : 720);
  if (!window.Create(L"SATR", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (only) {
    ::CloseHandle(only);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
