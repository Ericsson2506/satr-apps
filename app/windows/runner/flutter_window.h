#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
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
  // Only the |main| window answers to another start of the app. |hidden| starts
  // it next to the clock. |command| is done as soon as the app can.
  FlutterWindow(const flutter::DartProject& project, bool main, bool hidden,
                int command);
  virtual ~FlutterWindow();

  // What other programs can ask the open window for: another start of the app,
  // or the plugin for OpenDeck in ../opendeck.
  static constexpr int kCommandShow = 1;
  static constexpr int kCommandScreen = 2;
  static constexpr int kCommandCamera = 3;

  // The message with one of the commands in its first parameter.
  static UINT CommandMessage();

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
  void ShowTrayMenu();

  // Puts the picture and the text of the icon into |icon_|.
  void DescribeIcon();

  // The icon turns red while the person is live, and the plugin for OpenDeck
  // reads the same from the properties of the window.
  void SetStatus(const flutter::EncodableMap& status);

  // Tells the app what the person wants. It shows the window by itself, when
  // the app is not ready for anything else.
  void Command(int command);

  // A notification next to the clock. A click on it brings the window back and
  // tells the app about the |action|.
  void ShowNotice(const std::wstring& title, const std::wstring& text,
                  bool quiet, const std::string& action);

  // Leaves only the icon. Another way to close the window for good is Quit().
  void Hide();
  void Quit();

  // Brings the window back, also when it was hidden or minimized.
  void Reveal();

  const bool main_;
  // Whether Windows took the icon.
  bool tray_ = false;
  // As told by the app: 0 cannot share, 1 can share, 2 connects, 3 is live with
  // the screen, 4 with a camera.
  int state_ = 0;
  bool Sharing() const { return state_ >= 2; }
  std::wstring tip_ = L"SATR";
  std::string notice_action_;
  // Whether the window waits next to the clock.
  bool hidden_;
  int command_;
  bool told_about_tray_ = false;
  NOTIFYICONDATAW icon_ = {};

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  bool full_screen_ = false;
  LONG window_style_ = 0;
  WINDOWPLACEMENT window_placement_ = {sizeof(WINDOWPLACEMENT)};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
