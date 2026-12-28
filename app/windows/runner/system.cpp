#include "system.h"

#include <dwmapi.h>

#include <vector>

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

constexpr wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunName[] = L"SATR";

std::wstring ReadText(HKEY root, const std::wstring& key, const wchar_t* name,
                      DWORD flags = 0) {
  DWORD size = 0;
  if (RegGetValueW(root, key.c_str(), name, RRF_RT_REG_SZ | flags, nullptr,
                   nullptr, &size) != ERROR_SUCCESS) {
    return L"";
  }
  std::wstring text(size / sizeof(wchar_t), L'\0');
  if (RegGetValueW(root, key.c_str(), name, RRF_RT_REG_SZ | flags, nullptr,
                   text.data(), &size) != ERROR_SUCCESS) {
    return L"";
  }
  text.resize(wcsnlen(text.c_str(), text.size()));
  return text;
}

unsigned long long ToNumber(const FILETIME& time) {
  return static_cast<unsigned long long>(time.dwHighDateTime) << 32 |
         time.dwLowDateTime;
}

BOOL CALLBACK AddProgram(HWND window, LPARAM list) {
  if (!IsWindowVisible(window) || GetWindow(window, GW_OWNER)) {
    return TRUE;
  }
  // Windows keeps such windows of its own apps, though nobody sees them.
  DWORD cloaked = 0;
  DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked, sizeof(cloaked));
  wchar_t title[256];
  DWORD id = 0;
  GetWindowThreadProcessId(window, &id);
  if (cloaked || !GetWindowTextW(window, title, 256) ||
      id == GetCurrentProcessId()) {
    return TRUE;
  }
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, id);
  if (!process) {
    return TRUE;
  }
  std::wstring path(32768, L'\0');
  DWORD length = static_cast<DWORD>(path.size());
  FILETIME started, unused, now;
  if (QueryFullProcessImageNameW(process, 0, path.data(), &length) &&
      GetProcessTimes(process, &started, &unused, &unused, &unused)) {
    path.resize(length);
    GetSystemTimeAsFileTime(&now);
    const long long ticks =
        static_cast<long long>(ToNumber(now) - ToNumber(started));
    reinterpret_cast<EncodableList*>(list)->push_back(EncodableMap{
        {EncodableValue("window"),
         EncodableValue(std::to_string(reinterpret_cast<uintptr_t>(window)))},
        {EncodableValue("title"), EncodableValue(ToUtf8(title))},
        {EncodableValue("path"), EncodableValue(ToUtf8(path))},
        {EncodableValue("seconds"),
         EncodableValue(static_cast<int>(ticks > 0 ? ticks / 10000000 : 0))},
    });
  }
  CloseHandle(process);
  return TRUE;
}

}  // namespace

std::wstring ToWide(const std::string& text) {
  const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(),
                                       static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      wide.data(), size);
  return wide;
}

std::string ToUtf8(const std::wstring& text) {
  const int size =
      WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                          nullptr, 0, nullptr, nullptr);
  std::string narrow(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      narrow.data(), size, nullptr, nullptr);
  return narrow;
}

EncodableList RunningPrograms() {
  EncodableList programs;
  EnumWindows(AddProgram, reinterpret_cast<LPARAM>(&programs));
  return programs;
}

EncodableMap GameShops() {
  EncodableList gog;
  const std::wstring games = L"SOFTWARE\\GOG.com\\Games";
  HKEY key;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, games.c_str(), 0,
                    KEY_READ | KEY_WOW64_32KEY, &key) == ERROR_SUCCESS) {
    wchar_t id[256];
    for (DWORD i = 0;; i++) {
      DWORD length = 256;
      if (RegEnumKeyExW(key, i, id, &length, nullptr, nullptr, nullptr,
                        nullptr) != ERROR_SUCCESS) {
        break;
      }
      const std::wstring game = games + L"\\" + id;
      const auto read = [&game](const wchar_t* name) {
        return EncodableValue(ToUtf8(ReadText(HKEY_LOCAL_MACHINE, game, name,
                                              RRF_SUBKEY_WOW6432KEY)));
      };
      gog.push_back(EncodableMap{
          {EncodableValue("id"), EncodableValue(ToUtf8(id))},
          {EncodableValue("name"), read(L"gameName")},
          {EncodableValue("folder"), read(L"path")},
      });
    }
    RegCloseKey(key);
  }
  return {
      {EncodableValue("steam"),
       EncodableValue(ToUtf8(ReadText(
           HKEY_CURRENT_USER, L"Software\\Valve\\Steam", L"SteamPath")))},
      {EncodableValue("gog"), EncodableValue(gog)},
  };
}

bool StartsWithWindows() {
  return !ReadText(HKEY_CURRENT_USER, kRunKey, kRunName).empty();
}

void SetStartsWithWindows(bool on) {
  if (!on) {
    RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, kRunName);
    return;
  }
  std::wstring path(32768, L'\0');
  path.resize(GetModuleFileNameW(nullptr, path.data(),
                                 static_cast<DWORD>(path.size())));
  const std::wstring command = L"\"" + path + L"\" --hidden";
  RegSetKeyValueW(HKEY_CURRENT_USER, kRunKey, kRunName, REG_SZ,
                  command.c_str(),
                  static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
}

bool SetPriority(int level) {
  HANDLE process = GetCurrentProcess();
  SetPriorityClass(process, level >= 2   ? HIGH_PRIORITY_CLASS
                            : level == 1 ? ABOVE_NORMAL_PRIORITY_CLASS
                                         : NORMAL_PRIORITY_CLASS);

  // Windows slows down programs whose window is hidden or covered, which is
  // just what the app is during a game.
  PROCESS_POWER_THROTTLING_STATE power = {};
  power.Version = PROCESS_POWER_THROTTLING_CURRENT_VERSION;
  if (level > 0) {
    power.ControlMask = PROCESS_POWER_THROTTLING_EXECUTION_SPEED;
#ifdef PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION
    power.ControlMask |= PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION;
#endif
  }
  if (!SetProcessInformation(process, ProcessPowerThrottling, &power,
                             sizeof(power))) {
    // Windows 10 does not know the timers.
    power.ControlMask &= PROCESS_POWER_THROTTLING_EXECUTION_SPEED;
    SetProcessInformation(process, ProcessPowerThrottling, &power,
                          sizeof(power));
  }

  // Not in the headers of the SDK. 2 is normal, 3 above it, 4 high. The last
  // one is often only for administrators, and then 3 is still better.
  using SetGpuPriority = LONG(WINAPI*)(HANDLE, int);
  HMODULE library = GetModuleHandleW(L"gdi32.dll");
  const auto set_gpu_priority =
      library ? reinterpret_cast<SetGpuPriority>(GetProcAddress(
                    library, "D3DKMTSetProcessSchedulingPriorityClass"))
              : nullptr;
  if (!set_gpu_priority) {
    return level == 0;
  }
  const int wanted = 2 + (level < 0 ? 0 : level > 2 ? 2 : level);
  if (set_gpu_priority(process, wanted) >= 0) {
    return true;
  }
  if (wanted == 4) {
    set_gpu_priority(process, 3);
  }
  return false;
}
