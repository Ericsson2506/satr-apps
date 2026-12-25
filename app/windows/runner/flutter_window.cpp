#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kTrayIcon = 1;
constexpr UINT kMenuShow = 1;
constexpr UINT kMenuStop = 2;

// Sent to every window when the taskbar starts again, which loses its icons.
UINT TaskbarCreatedMessage() {
  static const UINT message = RegisterWindowMessageW(L"TaskbarCreated");
  return message;
}

std::wstring ToWide(const std::string& text) {
  const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(),
                                       static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      wide.data(), size);
  return wide;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool main)
    : project_(project), main_(main) {}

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

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

UINT FlutterWindow::ShowMessage() {
  static const UINT message = RegisterWindowMessageW(L"pl.wnryba.satr.show");
  return message;
}

void FlutterWindow::OnMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* flag = std::get_if<bool>(call.arguments());
  const auto* text = std::get_if<std::string>(call.arguments());
  if (call.method_name() == "setFullScreen" && flag) {
    SetFullScreen(*flag);
    result->Success();
  } else if (call.method_name() == "setTrayIcon" && flag) {
    SetTrayIcon(*flag);
    result->Success();
  } else if (call.method_name() == "showWindow") {
    Reveal();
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
  tray_ = false;
  if (icon_.hWnd) {
    Shell_NotifyIconW(NIM_DELETE, &icon_);
    icon_.hWnd = nullptr;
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
  if (message == ShowMessage() && main_) {
    Reveal();
    return 0;
  }
  if (message == TaskbarCreatedMessage() && tray_) {
    AddTrayIcon();
    return 0;
  }
  if (message == kTrayMessage) {
    if (LOWORD(lparam) == WM_LBUTTONUP) {
      Reveal();
    } else if (LOWORD(lparam) == WM_RBUTTONUP) {
      ShowTrayMenu();
    }
    return 0;
  }
  if (message == WM_CLOSE && tray_) {
    // The sharing goes on. The icon brings the window back.
    SetFullScreen(false);
    ShowWindow(hwnd, SW_HIDE);
    hidden_ = true;
    if (!told_about_tray_) {
      told_about_tray_ = true;
      NOTIFYICONDATAW note = icon_;
      note.uFlags = NIF_INFO;
      note.dwInfoFlags = NIIF_USER;
      wcscpy_s(note.szInfoTitle, L"Nadal udost\u0119pniasz ekran");
      wcscpy_s(note.szInfo,
               L"Kliknij ikon\u0119 SATR prawym przyciskiem, \u017ceby "
               L"zako\u0144czy\u0107.");
      Shell_NotifyIconW(NIM_MODIFY, &note);
    }
    return 0;
  }
  if (message == WM_ENDSESSION && wparam) {
    // Windows closes, or an update of the app needs its files.
    tray_ = false;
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

void FlutterWindow::SetTrayIcon(bool visible) {
  if (visible == tray_) {
    return;
  }
  tray_ = visible;
  if (visible) {
    AddTrayIcon();
    return;
  }
  Shell_NotifyIconW(NIM_DELETE, &icon_);
  icon_.hWnd = nullptr;
  if (hidden_) {
    // Nothing is left to do for a window the person has closed.
    PostMessageW(GetHandle(), WM_CLOSE, 0, 0);
  }
}

void FlutterWindow::AddTrayIcon() {
  icon_ = {};
  icon_.cbSize = sizeof(icon_);
  icon_.hWnd = GetHandle();
  icon_.uID = kTrayIcon;
  icon_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  icon_.uCallbackMessage = kTrayMessage;
  icon_.hIcon = static_cast<HICON>(LoadImageW(
      GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON),
      LR_SHARED));
  wcscpy_s(icon_.szTip, L"SATR: udost\u0119pniasz ekran");
  Shell_NotifyIconW(NIM_ADD, &icon_);
}

void FlutterWindow::ShowTrayMenu() {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kMenuShow, L"Poka\u017c SATR");
  AppendMenuW(menu, MF_STRING, kMenuStop,
              L"Zako\u0144cz udost\u0119pnianie");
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
  }
}

void FlutterWindow::Reveal() {
  HWND window = GetHandle();
  hidden_ = false;
  ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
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
