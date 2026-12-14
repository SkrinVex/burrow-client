#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shobjidl.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <cstring>
#include <string>
#include <vector>

#include "app_links/app_links_plugin_c_api.h"
#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr DWORD kShareCopyDataMagic = 0x42525753;
constexpr UINT kTrayRestoreMsg = WM_APP + 102;

bool HasBurrowLink(const std::vector<std::string>& args) {
  static constexpr char kScheme[] = "burrow://";
  for (const auto& s : args) {
    if (s.size() >= sizeof(kScheme) - 1) {
      bool match = true;
      for (size_t i = 0; i < sizeof(kScheme) - 1; ++i) {
        if (std::tolower(static_cast<unsigned char>(s[i])) != kScheme[i]) {
          match = false;
          break;
        }
      }
      if (match) return true;
    }
  }
  return false;
}

HWND FindExistingBurrowWindow() {
  struct SearchState {
    HWND found;
    wchar_t exe[MAX_PATH];
  } state = {};
  if (::GetModuleFileNameW(nullptr, state.exe, MAX_PATH) == 0) {
    return nullptr;
  }
  ::EnumWindows(
      [](HWND hwnd, LPARAM lp) -> BOOL {
        auto* s = reinterpret_cast<SearchState*>(lp);
        wchar_t cls[64] = {};
        if (::GetClassNameW(hwnd, cls, 64) == 0) {
          return TRUE;
        }
        if (::_wcsicmp(cls, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) {
          return TRUE;
        }
        DWORD pid = 0;
        ::GetWindowThreadProcessId(hwnd, &pid);
        HANDLE proc =
            ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
        if (proc == nullptr) {
          return TRUE;
        }
        wchar_t other_exe[MAX_PATH] = {};
        DWORD len = MAX_PATH;
        BOOL ok = ::QueryFullProcessImageNameW(proc, 0, other_exe, &len);
        ::CloseHandle(proc);
        if (ok && ::_wcsicmp(other_exe, s->exe) == 0) {
          s->found = hwnd;
          return FALSE;
        }
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&state));
  return state.found;
}

void RestoreAndForwardArgs(HWND target, const std::vector<std::string>& args) {
  ::PostMessageW(target, kTrayRestoreMsg, 0, 0);
  WINDOWPLACEMENT place = {sizeof(WINDOWPLACEMENT)};
  ::GetWindowPlacement(target, &place);
  if (place.showCmd == SW_SHOWMAXIMIZED) {
    ::ShowWindow(target, SW_SHOWMAXIMIZED);
  } else if (place.showCmd == SW_SHOWMINIMIZED) {
    ::ShowWindow(target, SW_RESTORE);
  } else {
    ::ShowWindow(target, SW_NORMAL);
  }
  ::SetWindowPos(target, HWND_TOP, 0, 0, 0, 0,
                 SWP_SHOWWINDOW | SWP_NOSIZE | SWP_NOMOVE);
  ::SetForegroundWindow(target);

  if (!args.empty()) {
    std::string payload;
    for (size_t i = 0; i < args.size(); ++i) {
      if (i > 0) {
        payload.push_back('\n');
      }
      payload.append(args[i]);
    }
    COPYDATASTRUCT cds = {};
    cds.dwData = kShareCopyDataMagic;
    cds.cbData = static_cast<DWORD>(payload.size());
    cds.lpData = payload.data();
    ::SendMessageW(target, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&cds));
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  ::SetCurrentProcessExplicitAppUserModelID(L"Burrow.Messenger");

  std::vector<std::string> command_line_arguments = GetCommandLineArguments();

  if (HasBurrowLink(command_line_arguments) && SendAppLinkToInstance()) {
    HWND existing = FindExistingBurrowWindow();
    if (existing != nullptr) {
      ::PostMessageW(existing, kTrayRestoreMsg, 0, 0);
    }
    return EXIT_SUCCESS;
  }

  HANDLE instance_mutex =
      ::CreateMutexW(nullptr, FALSE, L"Local\\BurrowMessengerSingleInstance");
  if (instance_mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = FindExistingBurrowWindow();
    if (existing != nullptr) {
      RestoreAndForwardArgs(existing, command_line_arguments);
      ::CloseHandle(instance_mutex);
      return EXIT_SUCCESS;
    }
  }

  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Burrow", origin, size)) {
    if (instance_mutex != nullptr) {
      ::CloseHandle(instance_mutex);
    }
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (instance_mutex != nullptr) {
    ::CloseHandle(instance_mutex);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
