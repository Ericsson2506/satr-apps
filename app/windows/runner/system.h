#ifndef RUNNER_SYSTEM_H_
#define RUNNER_SYSTEM_H_

#include <flutter/encodable_value.h>
#include <windows.h>

#include <string>

std::wstring ToWide(const std::string& text);
std::string ToUtf8(const std::wstring& text);

// The programs that have a window, the one on top first: "window", "title",
// "path" and for how many "seconds" each of them runs.
flutter::EncodableList RunningPrograms();

// Where games are: the folder of "steam" and the list of "gog" games. The rest
// is in files that the app reads by itself.
flutter::EncodableMap GameShops();

// Whether the app starts with Windows, for the current person only.
bool StartsWithWindows();
void SetStartsWithWindows(bool on);

// How much the app is preferred over other programs, such as a game: 0 as
// Windows wants, 1 more, 2 a lot. Returns false when the graphics card did not
// agree, which has a queue of its own.
bool SetPriority(int level);

#endif  // RUNNER_SYSTEM_H_
