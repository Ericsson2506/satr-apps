#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <shellapi.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // Only the |main| window answers to another start of the app.
  FlutterWindow(const flutter::DartProject& project, bool main);
  virtual ~FlutterWindow();

  // The message another start of the app sends to the window that is open.
  static UINT ShowMessage();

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

  // Covers the whole screen with the window, or puts it back where it was.
  void SetFullScreen(bool full_screen);

  void OnMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // The icon next to the clock. The main window always has it.
  void AddTrayIcon();
  void SetTip();
  void ShowTrayMenu();

  // The menu of the icon can end the sharing.
  void SetSharing(bool sharing);

  // A notification next to the clock. A click on it brings the window back.
  void ShowNotice(const std::wstring& title, const std::wstring& text,
                  bool quiet);

  // Leaves only the icon. Another way to close the window for good is Quit().
  void Hide();
  void Quit();

  // Brings the window back, also when it was hidden or minimized.
  void Reveal();

  const bool main_;
  // Whether Windows took the icon.
  bool tray_ = false;
  bool sharing_ = false;
  bool told_about_tray_ = false;
  NOTIFYICONDATAW icon_ = {};

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  bool full_screen_ = false;
  LONG window_style_ = 0;
  WINDOWPLACEMENT window_placement_ = {sizeof(WINDOWPLACEMENT)};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
