#include "flutter_window.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "system.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kQuitMessage = WM_APP + 2;
constexpr UINT kTrayIcon = 1;
constexpr UINT kMenuShow = 1;
constexpr UINT kMenuStop = 2;
constexpr UINT kMenuQuit = 3;
constexpr UINT kMenuShare = 4;
constexpr UINT_PTR kTrayTimer = 1;
constexpr UINT_PTR kQuitTimer = 2;
constexpr int kHotkey = 1;

// Properties of the window for the plugin for OpenDeck, which looks for the
// first one. Each number is one more than it means, because 0 is no property.
constexpr wchar_t kStateProperty[] = L"pl.wnryba.satr.state";
constexpr wchar_t kOnlineProperty[] = L"pl.wnryba.satr.online";
constexpr wchar_t kLiveProperty[] = L"pl.wnryba.satr.live";

// Sent to every window when the taskbar starts again, which loses its icons.
UINT TaskbarCreatedMessage() {
  static const UINT message = RegisterWindowMessageW(L"TaskbarCreated");
  return message;
}

int GetInt(const flutter::EncodableMap& map, const char* key) {
  const auto found = map.find(flutter::EncodableValue(key));
  const auto* number =
      found == map.end() ? nullptr : std::get_if<int>(&found->second);
  return number ? *number : 0;
}

std::string GetText(const flutter::EncodableMap& map, const char* key) {
  const auto found = map.find(flutter::EncodableValue(key));
  const auto* text =
      found == map.end() ? nullptr : std::get_if<std::string>(&found->second);
  return text ? *text : std::string();
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool main,
                             bool hidden, int command)
    : project_(project), main_(main), hidden_(hidden), command_(command) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "satr/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    OnMethodCall(call, std::move(result));
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  if (main_) {
    AddTrayIcon();
    SetPropW(GetHandle(), kStateProperty, reinterpret_cast<HANDLE>(1));
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!hidden_) {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

UINT FlutterWindow::CommandMessage() {
  static const UINT message = RegisterWindowMessageW(L"pl.wnryba.satr.command");
  return message;
}

void FlutterWindow::OnMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* flag = std::get_if<bool>(call.arguments());
  const auto* text = std::get_if<std::string>(call.arguments());
  const auto* number = std::get_if<int>(call.arguments());
  const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
  if (call.method_name() == "setFullScreen" && flag) {
    SetFullScreen(*flag);
    result->Success();
  } else if (call.method_name() == "setStatus" && map) {
    SetStatus(*map);
    result->Success();
  } else if (call.method_name() == "isHidden") {
    result->Success(flutter::EncodableValue(hidden_));
  } else if (call.method_name() == "takeCommand") {
    result->Success(flutter::EncodableValue(command_));
    command_ = 0;
  } else if (call.method_name() == "programs") {
    result->Success(flutter::EncodableValue(RunningPrograms()));
  } else if (call.method_name() == "gameShops") {
    result->Success(flutter::EncodableValue(GameShops()));
  } else if (call.method_name() == "startsWithWindows") {
    result->Success(flutter::EncodableValue(StartsWithWindows()));
  } else if (call.method_name() == "setStartsWithWindows" && flag) {
    SetStartsWithWindows(*flag);
    result->Success();
  } else if (call.method_name() == "setPriority" && number) {
    result->Success(flutter::EncodableValue(SetPriority(*number)));
  } else if (call.method_name() == "setHotkey" && map) {
    UnregisterHotKey(GetHandle(), kHotkey);
    const int key = GetInt(*map, "key");
    result->Success(flutter::EncodableValue(
        key == 0 || RegisterHotKey(GetHandle(), kHotkey,
                                   GetInt(*map, "modifiers") | MOD_NOREPEAT,
                                   key) != FALSE));
  } else if (call.method_name() == "quit") {
    result->Success();
    // Not at once: the engine is still in this call.
    PostMessageW(GetHandle(), kQuitMessage, 0, 0);
  } else if (call.method_name() == "showWindow") {
    Reveal();
    result->Success();
  } else if (call.method_name() == "showNotice" && map) {
    const auto quiet = map->find(flutter::EncodableValue("quiet"));
    // In front, the window shows the news itself.
    if (tray_ && GetForegroundWindow() != GetHandle()) {
      ShowNotice(ToWide(GetText(*map, "title")), ToWide(GetText(*map, "text")),
                 quiet != map->end() &&
                     quiet->second == flutter::EncodableValue(true),
                 GetText(*map, "action"));
    }
    result->Success();
  } else if (call.method_name() == "setTitle" && text) {
    SetWindowTextW(GetHandle(), ToWide(*text).c_str());
    result->Success();
  } else if (call.method_name() == "windowExists" && text) {
    const auto id = _strtoui64(text->c_str(), nullptr, 10);
    result->Success(flutter::EncodableValue(
        IsWindow(reinterpret_cast<HWND>(static_cast<uintptr_t>(id))) != FALSE));
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::OnDestroy() {
  if (tray_) {
    Shell_NotifyIconW(NIM_DELETE, &icon_);
    tray_ = false;
  }
  UnregisterHotKey(GetHandle(), kHotkey);
  for (const auto* name : {kStateProperty, kOnlineProperty, kLiveProperty}) {
    RemovePropW(GetHandle(), name);
  }
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == CommandMessage() && main_) {
    Command(static_cast<int>(wparam));
    return 0;
  }
  if (message == WM_HOTKEY && wparam == kHotkey) {
    Command(kCommandScreen);
    return 0;
  }
  if (message == TaskbarCreatedMessage() && main_) {
    AddTrayIcon();
    return 0;
  }
  if (message == kTrayMessage) {
    if (LOWORD(lparam) == WM_LBUTTONUP ||
        LOWORD(lparam) == NIN_BALLOONUSERCLICK) {
      Reveal();
      if (LOWORD(lparam) == NIN_BALLOONUSERCLICK && channel_ &&
          !notice_action_.empty()) {
        channel_->InvokeMethod("noticeOpened",
                               std::make_unique<flutter::EncodableValue>(
                                   notice_action_));
      }
    } else if (LOWORD(lparam) == WM_RBUTTONUP) {
      ShowTrayMenu();
    }
    return 0;
  }
  if (message == WM_TIMER && wparam == kTrayTimer) {
    AddTrayIcon();
    return 0;
  }
  if (message == kQuitMessage ||
      (message == WM_TIMER && wparam == kQuitTimer)) {
    DestroyWindow(hwnd);
    return 0;
  }
  // Without the icon nothing could bring the window back, so then it closes.
  if (message == WM_CLOSE && tray_) {
    Hide();
    return 0;
  }
  if (message == WM_ENDSESSION && wparam) {
    // Windows closes, or an update of the app needs its files.
    DestroyWindow(hwnd);
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::SetStatus(const flutter::EncodableMap& status) {
  state_ = GetInt(status, "state");
  tip_ = ToWide(GetText(status, "tip"));
  const auto publish = [this](const wchar_t* name, int value) {
    SetPropW(GetHandle(), name,
             reinterpret_cast<HANDLE>(static_cast<intptr_t>(value) + 1));
  };
  publish(kStateProperty, state_);
  publish(kOnlineProperty, GetInt(status, "online"));
  publish(kLiveProperty, GetInt(status, "live"));
  if (tray_) {
    DescribeIcon();
    Shell_NotifyIconW(NIM_MODIFY, &icon_);
  }
}

void FlutterWindow::Command(int command) {
  if (command < kCommandShow || command > kCommandCamera) {
    return;
  }
  if (command == kCommandShow || state_ == 0 || !channel_) {
    Reveal();
  } else {
    channel_->InvokeMethod("command",
                           std::make_unique<flutter::EncodableValue>(command));
  }
}

void FlutterWindow::DescribeIcon() {
  wcsncpy_s(icon_.szTip, tip_.c_str(), _TRUNCATE);
  icon_.hIcon = static_cast<HICON>(LoadImageW(
      GetModuleHandleW(nullptr),
      MAKEINTRESOURCEW(Sharing() ? IDI_LIVE_ICON : IDI_APP_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON),
      LR_SHARED));
}

void FlutterWindow::AddTrayIcon() {
  icon_ = {};
  icon_.cbSize = sizeof(icon_);
  icon_.hWnd = GetHandle();
  icon_.uID = kTrayIcon;
  icon_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  icon_.uCallbackMessage = kTrayMessage;
  DescribeIcon();
  tray_ = Shell_NotifyIconW(NIM_ADD, &icon_) ||
          // It may be there although Windows answered too late.
          Shell_NotifyIconW(NIM_MODIFY, &icon_);
  // The taskbar may not be ready yet.
  if (tray_) {
    KillTimer(GetHandle(), kTrayTimer);
  } else {
    SetTimer(GetHandle(), kTrayTimer, 2000, nullptr);
  }
}

void FlutterWindow::ShowTrayMenu() {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kMenuShow, L"Poka\u017c SATR");
  if (Sharing()) {
    AppendMenuW(menu, MF_STRING, kMenuStop,
                L"Zako\u0144cz udost\u0119pnianie");
  } else if (state_ == 1) {
    AppendMenuW(menu, MF_STRING, kMenuShare, L"Udost\u0119pnij ekran");
  }
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuQuit, L"Zamknij SATR");
  SetMenuDefaultItem(menu, kMenuShow, FALSE);
  POINT point;
  GetCursorPos(&point);
  // Without this the menu would stay open after a click somewhere else.
  SetForegroundWindow(GetHandle());
  const UINT chosen =
      TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                     point.x, point.y, 0, GetHandle(), nullptr);
  DestroyMenu(menu);
  if (chosen == kMenuShow) {
    Reveal();
  } else if (chosen == kMenuStop && channel_) {
    channel_->InvokeMethod("stopSharing", nullptr);
  } else if (chosen == kMenuShare) {
    Command(kCommandScreen);
  } else if (chosen == kMenuQuit) {
    Quit();
  }
}

void FlutterWindow::Quit() {
  HWND window = GetHandle();
  ShowWindow(window, SW_HIDE);
  if (!Sharing() || !channel_) {
    PostMessageW(window, kQuitMessage, 0, 0);
    return;
  }
  // The stream leaves the list of the site first, unless that takes too long.
  SetTimer(window, kQuitTimer, 5000, nullptr);
  const auto quit = [window]() { PostMessageW(window, kQuitMessage, 0, 0); };
  channel_->InvokeMethod(
      "stopSharing", nullptr,
      std::make_unique<
          flutter::MethodResultFunctions<flutter::EncodableValue>>(
          [quit](const flutter::EncodableValue*) { quit(); },
          [quit](const std::string&, const std::string&,
                 const flutter::EncodableValue*) { quit(); },
          quit));
}

void FlutterWindow::Hide() {
  SetFullScreen(false);
  ShowWindow(GetHandle(), SW_HIDE);
  hidden_ = true;
  if (channel_) {
    channel_->InvokeMethod("hidden",
                           std::make_unique<flutter::EncodableValue>(true));
  }
  if (told_about_tray_) {
    return;
  }
  told_about_tray_ = true;
  ShowNotice(Sharing() ? L"Nadal nadajesz na \u017cywo"
                       : L"SATR dzia\u0142a dalej",
             L"Ikona SATR jest przy zegarze. Je\u015bli jej nie wida\u0107, "
             L"kliknij strza\u0142k\u0119 ^ i przeci\u0105gnij j\u0105 na pasek.",
             false, "");
}

void FlutterWindow::ShowNotice(const std::wstring& title,
                               const std::wstring& text, bool quiet,
                               const std::string& action) {
  notice_action_ = action;
  NOTIFYICONDATAW note = icon_;
  note.uFlags = NIF_INFO;
  note.dwInfoFlags = NIIF_USER | (quiet ? NIIF_NOSOUND : 0);
  // Names can be longer than Windows takes.
  wcsncpy_s(note.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(note.szInfo, text.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &note);
}

void FlutterWindow::Reveal() {
  HWND window = GetHandle();
  hidden_ = false;
  ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
  if (channel_) {
    channel_->InvokeMethod("hidden",
                           std::make_unique<flutter::EncodableValue>(false));
  }
}

void FlutterWindow::SetFullScreen(bool full_screen) {
  if (full_screen == full_screen_) {
    return;
  }
  HWND window = GetHandle();
  if (full_screen) {
    MONITORINFO monitor = {sizeof(MONITORINFO)};
    if (!GetWindowPlacement(window, &window_placement_) ||
        !GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      return;
    }
    window_style_ = GetWindowLong(window, GWL_STYLE);
    SetWindowLong(window, GWL_STYLE, window_style_ & ~WS_OVERLAPPEDWINDOW);
    const RECT& area = monitor.rcMonitor;
    SetWindowPos(window, HWND_TOP, area.left, area.top, area.right - area.left,
                 area.bottom - area.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    SetWindowLong(window, GWL_STYLE, window_style_);
    SetWindowPlacement(window, &window_placement_);
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
  }
  full_screen_ = full_screen;
}
